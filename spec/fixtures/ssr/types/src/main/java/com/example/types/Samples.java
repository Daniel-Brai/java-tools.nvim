package com.example.types;

import java.io.File;
import java.util.HashMap;
import java.util.Iterator;
import java.util.List;
import java.util.Map;
import java.util.Optional;
import java.util.Set;
import java.util.concurrent.ConcurrentHashMap;

public class Samples {

    private Optional<String> nickField = Optional.empty();
    private Map<String, Integer> countsField = new HashMap<>();
    private HashMap<String, Long> bytesField = new HashMap<>();
    private ConcurrentHashMap<String, Integer> hitsField = new ConcurrentHashMap<>();
    private List<String> namesField = List.of();
    private Set<String> tagsField = Set.of();
    private Iterator<String> cursorField = List.<String>of().iterator();
    private byte[] dataField = new byte[0];
    private boolean readyField;
    private Boolean flagField;
    private String titleField = "";
    private File fileField = new File("data.txt");

    Map<String, Integer> counts() {
        return countsField;
    }

    void fields() {
        sink(nickField);
        sink(countsField);
        sink(bytesField);
        sink(hitsField);
        sink(namesField);
        sink(tagsField);
        sink(cursorField);
        sink(dataField);
        sink(readyField);
        sink(flagField);
        sink(titleField);
        sink(fileField);
    }

    void locals() {
        Optional<String> nickLocal = Optional.empty();
        Map<String, Integer> countsLocal = new HashMap<>();
        HashMap<String, Long> bytesLocal = new HashMap<>();
        ConcurrentHashMap<String, Integer> hitsLocal = new ConcurrentHashMap<>();
        List<String> namesLocal = List.of();
        Set<String> tagsLocal = Set.of();
        Iterator<String> cursorLocal = namesLocal.iterator();
        byte[] dataLocal = new byte[0];
        boolean readyLocal = true;
        Boolean flagLocal = Boolean.TRUE;
        String titleLocal = "";
        File fileLocal = new File("data.txt");

        sink(nickLocal);
        sink(countsLocal);
        sink(bytesLocal);
        sink(hitsLocal);
        sink(namesLocal);
        sink(tagsLocal);
        sink(cursorLocal);
        sink(dataLocal);
        sink(readyLocal);
        sink(flagLocal);
        sink(titleLocal);
        sink(fileLocal);
    }

    void parameters(Optional<String> nickParam, Map<String, Integer> countsParam, byte[] dataParam,
            boolean readyParam, java.io.File fileParam) {
        sink(nickParam);
        sink(countsParam);
        sink(dataParam);
        sink(readyParam);
        sink(fileParam);
    }

    void receivers() {
        sink(counts().size());
        sink(this.countsField.keySet());
        sink(namesField.iterator());
    }

    private void sink(Object value) {
    }
}
