import java.io.BufferedReader;
import java.io.BufferedWriter;
import java.io.IOException;
import java.io.InputStreamReader;
import java.io.OutputStreamWriter;
import java.io.Writer;
import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.net.Socket;
import java.nio.charset.StandardCharsets;
import java.util.Map;
import java.util.concurrent.ConcurrentLinkedQueue;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.concurrent.atomic.LongAdder;
import java.util.concurrent.locks.LockSupport;

/**
 * The socket to Neovim. The application's threads only add records to a lock-free queue,
 * and a record that finds it full is counted and dropped, so a slow Neovim never slows the
 * application. One daemon thread writes and parks while there is nothing to write. An
 * application thread wakes it only when it is parked. One more reads "pause", "resume" and
 * "stop".
 */
final class CaptureSink {

    private static final int CAPACITY = 16_384;

    private final Socket socket;

    private final Writer out;

    private final ConcurrentLinkedQueue<CaptureRecord> queue = new ConcurrentLinkedQueue<>();

    private final AtomicInteger size = new AtomicInteger();

    private final LongAdder dropped = new LongAdder();

    private volatile boolean parked;

    private volatile boolean open = true;

    volatile boolean paused;

    private Thread writer;

    private CaptureSink(Socket socket) throws IOException {
        this.socket = socket;
        this.out = new BufferedWriter(new OutputStreamWriter(socket.getOutputStream(), StandardCharsets.UTF_8), 1 << 16);
    }

    static CaptureSink open(int port, String token) throws IOException {
        Socket socket = new Socket();
        socket.connect(new InetSocketAddress(InetAddress.getLoopbackAddress(), port), 2000);
        socket.setTcpNoDelay(true);
        CaptureSink sink = new CaptureSink(socket);
        sink.out.write(token);
        sink.out.write('\n');
        sink.out.flush();
        return sink;
    }

    void start(Map<String, Object> hello) throws IOException {
        StringBuilder line = new StringBuilder(256);
        CaptureJson.object(line, hello);
        out.write(line.append('\n').toString());
        out.flush();
        writer = daemon("java-tools-capture-writer", this::write);
        writer.start();
        daemon("java-tools-capture-reader", this::read).start();
    }

    /** Called on the application's thread. */
    void offer(CaptureRecord r) {
        if (size.incrementAndGet() > CAPACITY) {
            size.decrementAndGet();
            dropped.increment();
            return;
        }

        if (!r.transaction) {
            r.walk();
        }

        queue.offer(r);

        if (parked) {
            LockSupport.unpark(writer);
        }
    }

    private void write() {
        StringBuilder line = new StringBuilder(4096);

        try {
            while (open && !Thread.currentThread().isInterrupted()) {
                CaptureRecord r = queue.poll();

                if (r == null) {
                    idle();
                    continue;
                }

                size.decrementAndGet();
                line.setLength(0);

                try {
                    r.write(line);
                } catch (RuntimeException | LinkageError e) {
                    // One record that can't be written must not end the capture.
                    dropped.increment();
                    continue;
                }

                out.append(line).append('\n');
            }
        } catch (Throwable e) {
            close();
        }
    }

    /** Flushes what was written, then parks until an application thread adds a record. */
    private void idle() throws IOException {
        long lost = dropped.sumThenReset();

        if (lost > 0) {
            out.write("{\"t\":\"dropped\",\"count\":" + lost + "}\n");
        }

        out.flush();
        parked = true;

        if (queue.isEmpty()) {
            LockSupport.park(this);
        }

        parked = false;
    }

    private void read() {
        try (BufferedReader in = new BufferedReader(
                new InputStreamReader(socket.getInputStream(), StandardCharsets.UTF_8))) {
            String line;

            while ((line = in.readLine()) != null) {
                switch (line) {
                    case "pause":
                        paused = true;
                        break;
                    case "resume":
                        paused = false;
                        break;
                    case "stop":
                        close();
                        return;
                    default:
                        break;
                }
            }
        } catch (IOException ignored) {
            // The socket closed: Neovim went away or stopped the capture.
        }

        close();
    }

    void closeSocket() {
        try {
            socket.close();
        } catch (IOException ignored) {
            // Already closed.
        }
    }

    private void close() {
        open = false;

        if (JavaToolsCapture.sink == this) {
            JavaToolsCapture.uninstall();
        }

        if (writer != null) {
            writer.interrupt();
        }

        try {
            socket.close();
        } catch (IOException ignored) {
            // Already closed.
        }
    }

    private static Thread daemon(String name, Runnable body) {
        Thread t = new Thread(body, name);
        t.setDaemon(true);
        return t;
    }
}
