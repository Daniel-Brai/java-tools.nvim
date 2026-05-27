---@mod java-tools.tools.logging.templates logging config templates
---@brief [[
---logback-spring.xml and log4j2-spring.xml with a console appender, a rolling file
---and per-profile levels.
---@brief ]]

local M = {}

---@param app string
---@param pkg string|nil
---@return string
function M.logback(app, pkg)
  pkg = pkg or 'com.example'

  return ([[<?xml version="1.0" encoding="UTF-8"?>
<configuration scan="true" scanPeriod="30 seconds">

    <include resource="org/springframework/boot/logging/logback/defaults.xml"/>

    <springProperty scope="context" name="appName" source="spring.application.name" defaultValue="%s"/>
    <property name="LOG_DIR" value="${LOG_PATH:-logs}"/>
    <property name="FILE_PATTERN" value="%%d{yyyy-MM-dd HH:mm:ss.SSS} %%-5level [%%thread] %%logger{36} - %%msg%%n"/>

    <appender name="CONSOLE" class="ch.qos.logback.core.ConsoleAppender">
        <encoder>
            <pattern>${CONSOLE_LOG_PATTERN}</pattern>
            <charset>UTF-8</charset>
        </encoder>
    </appender>

    <appender name="FILE" class="ch.qos.logback.core.rolling.RollingFileAppender">
        <file>${LOG_DIR}/${appName}.log</file>
        <encoder>
            <pattern>${FILE_PATTERN}</pattern>
            <charset>UTF-8</charset>
        </encoder>
        <rollingPolicy class="ch.qos.logback.core.rolling.SizeAndTimeBasedRollingPolicy">
            <fileNamePattern>${LOG_DIR}/${appName}.%%d{yyyy-MM-dd}.%%i.log.gz</fileNamePattern>
            <maxFileSize>10MB</maxFileSize>
            <maxHistory>30</maxHistory>
            <totalSizeCap>1GB</totalSizeCap>
        </rollingPolicy>
    </appender>

    <appender name="ASYNC_FILE" class="ch.qos.logback.classic.AsyncAppender">
        <appender-ref ref="FILE"/>
        <queueSize>1024</queueSize>
        <neverBlock>true</neverBlock>
    </appender>

    <springProfile name="dev | local | default">
        <logger name="%s" level="DEBUG"/>
        <root level="INFO">
            <appender-ref ref="CONSOLE"/>
        </root>
    </springProfile>

    <springProfile name="test">
        <root level="WARN">
            <appender-ref ref="CONSOLE"/>
        </root>
    </springProfile>

    <springProfile name="prod">
        <logger name="%s" level="INFO"/>
        <root level="WARN">
            <appender-ref ref="CONSOLE"/>
            <appender-ref ref="ASYNC_FILE"/>
        </root>
    </springProfile>

</configuration>
]]):format(app, pkg, pkg)
end

---@param app string
---@param pkg string|nil
---@return string
function M.log4j2(app, pkg)
  pkg = pkg or 'com.example'

  return ([[<?xml version="1.0" encoding="UTF-8"?>
<Configuration status="WARN" monitorInterval="30">

    <Properties>
        <Property name="LOG_DIR">${sys:LOG_PATH:-logs}</Property>
        <Property name="APP">%s</Property>
        <Property name="PATTERN">%%d{yyyy-MM-dd HH:mm:ss.SSS} %%-5level [%%t] %%c{1.} - %%msg%%n</Property>
    </Properties>

    <Appenders>
        <Console name="CONSOLE" target="SYSTEM_OUT">
            <PatternLayout pattern="%%highlight{${PATTERN}}"/>
        </Console>

        <RollingFile name="FILE" fileName="${LOG_DIR}/${APP}.log"
                     filePattern="${LOG_DIR}/${APP}.%%d{yyyy-MM-dd}.%%i.log.gz">
            <PatternLayout pattern="${PATTERN}"/>
            <Policies>
                <TimeBasedTriggeringPolicy/>
                <SizeBasedTriggeringPolicy size="10 MB"/>
            </Policies>
            <DefaultRolloverStrategy max="30"/>
        </RollingFile>
    </Appenders>

    <Loggers>
        <SpringProfile name="dev | local | default">
            <Logger name="%s" level="debug"/>
        </SpringProfile>
        <SpringProfile name="prod">
            <Logger name="%s" level="info"/>
        </SpringProfile>

        <Root level="info">
            <AppenderRef ref="CONSOLE"/>
            <AppenderRef ref="FILE"/>
        </Root>
    </Loggers>

</Configuration>
]]):format(app, pkg, pkg)
end

return M
