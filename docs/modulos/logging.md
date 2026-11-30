---
title: archbase-logging
sidebar_position: 9
---

# archbase-logging

Duas peças:

- `CorrelationIdFilter`, um filtro servlet que põe um correlation id por requisição HTTP no MDC do SLF4J e o devolve
  num cabeçalho da resposta;
- `StructuredLogger`, utilitário **estático** que põe pares chave-valor no MDC durante uma chamada de log.

O módulo **não configura formato de saída**. Para os campos aparecerem no log, o padrão do Logback/Log4j2 da
aplicação precisa incluí-los (`%X{correlationId}`) ou usar um encoder que exporte o MDC. Também não há log de
requisição/resposta HTTP, markers, métricas nem propagação por mensageria. Para registrar chamadas de controller,
veja [archbase-resource-logger](/docs/modulos/resource-logger).

## Instalação

```xml
<dependency>
    <groupId>br.com.archbase</groupId>
    <artifactId>archbase-logging</artifactId>
    <version>4.1.0</version>
</dependency>
```

Também chega pelo `archbase-starter-messaging`. **Não** vem no `archbase-starter-core`.

## Auto-configuração

`ArchbaseLoggingAutoConfiguration`, registrada em `AutoConfiguration.imports`. **Desligada por padrão**: precisa de
`archbase.logging.enabled=true`.

| Condição | O que registra |
|---|---|
| `archbase.logging.enabled=true` | `ArchbaseLoggingProperties` |
| o acima, aplicação web, `jakarta.servlet.Filter` no classpath e `archbase.logging.correlation-id-filter-enabled` (padrão `true`) | `FilterRegistrationBean<CorrelationIdFilter>` em `/*`, ordem `Ordered.HIGHEST_PRECEDENCE`, nome `CorrelationIdFilter` |

| Propriedade | Padrão | Efeito |
|---|---|---|
| `archbase.logging.enabled` | `false` | Liga a auto-configuração |
| `archbase.logging.correlation-id-filter-enabled` | `true` | Registra o filtro |
| `archbase.logging.correlation-header` | `X-Correlation-ID` | Cabeçalho lido **primeiro no pedido** e onde o id é devolvido na resposta |

```properties
archbase.logging.enabled=true
archbase.logging.correlation-header=X-Request-ID
```

`ArchbaseLoggingProperties` declara ainda `http-logging-enabled`, `application-name` e `http-logging.*`
(`log-request-body`, `log-response-body`, `max-payload-size`, `obscured-headers`, `ignored-uris`). **Nenhuma delas
tem efeito**: não há código que as leia.

## CorrelationIdFilter

Para cada requisição:

1. procura o id no cabeçalho configurado e depois em `X-Correlation-ID`, `Correlation-ID`, `x-request-id` e
   `x-vcap-request-id`, nessa ordem; usa o primeiro não vazio;
2. sem nenhum, gera um UUID sem hífens (`StructuredLogger.generateCorrelationId()`);
3. põe o valor no MDC com a chave `correlationId` e no cabeçalho de resposta configurado;
4. remove `correlationId` do MDC ao fim da requisição.

O valor recebido do cliente é usado como veio, sem validação de tamanho ou formato.

O filtro não age em health checks: caminhos com um **segmento** `health`, `readiness` ou `liveness`
(`/actuator/health`, `/actuator/health/liveness`, `/readiness`). `/api/healthcare` é filtrado normalmente.

Fora da auto-configuração, o filtro pode ser instanciado à mão: `new CorrelationIdFilter()` ou
`new CorrelationIdFilter("X-Meu-Header")`.

:::note Mudanças na 4.0.0
Antes, o cabeçalho configurado só valia na resposta (o pedido era lido só pela lista fixa), e o filtro pulava
qualquer caminho que **contivesse** `/health`, `/readiness` ou `/liveness`.
:::

### Exibindo o id no log

```xml
<!-- logback-spring.xml -->
<pattern>%d{HH:mm:ss.SSS} %-5level [%X{correlationId}] %logger{36} - %msg%n</pattern>
```

## StructuredLogger

Classe final com métodos estáticos (`br.com.archbase.logging.StructuredLogger`). Todas as mensagens saem pelo logger
de nome `br.com.archbase.logging.StructuredLogger`, **não** pelo da classe que chama — o nível desse logger é o que
vale.

```java
import br.com.archbase.logging.StructuredLogger;

StructuredLogger.info("Exportação iniciada", "userId", "123", "operation", "export");
StructuredLogger.error("Falha na exportação", ex, "userId", "123");

// mensagem só é montada se o nível estiver ligado
StructuredLogger.log("debug", () -> "Dado: " + calculoCaro());

StructuredLogger.withCorrelationId("job-42")
        .withField("lote", "7")
        .info("Lote processado");
```

| Método | Comportamento |
|---|---|
| `info`, `warn`, `error`, `debug`, `trace(String, Object...)` | Põe os pares no MDC (valor `null` é ignorado), registra a mensagem e devolve essas chaves ao valor de antes |
| `error(String, Throwable, Object...)` | Igual, com a exceção |
| `log(String level, Supplier<String>)` | Nível por nome (`info`, `warn`, `error`, `debug`, `trace`); nome desconhecido não registra nada |
| `generateCorrelationId()` | UUID sem hífens |
| `setCorrelationId`, `getCorrelationId` | Grava e lê `correlationId` no MDC |
| `setTracingContext(traceId, spanId)` | Grava `traceId` e `spanId` no MDC (valores `null` ignorados) |
| `withCorrelationId(id)`, `withNewCorrelationId()` | `LoggerContext` encadeável (`withField`, `info`, `warn`, `error`, `debug`, `clear`) |
| `clear()` | `MDC.clear()` |

Pontos que surpreendem:

- Número ímpar de argumentos chave-valor lança `IllegalArgumentException`.
- `withCorrelationId` e `withField` gravam no MDC e **não removem**: os valores ficam na thread até um `clear()`. Em
  pool de threads (jobs, consumidores), chame `clear()` ao terminar.
- `micrometer-tracing` é dependência opcional do pom, mas nada no módulo a usa: `traceId`/`spanId` só entram no MDC
  por `setTracingContext`.
- Até a 3.5.1, depois de cada chamada com pares o MDC era apagado inteiro (só `correlationId`, `traceId` e `spanId`
  eram repostos), e o que a aplicação tinha posto nele se perdia.

### Job fora de requisição HTTP

```java
public void processarLote(String loteId) {
    StructuredLogger.setCorrelationId(StructuredLogger.generateCorrelationId());
    try {
        StructuredLogger.info("Processando lote", "loteId", loteId);
        // ...
    } finally {
        StructuredLogger.clear();
    }
}
```

## Próximos passos

- [archbase-resource-logger](/docs/modulos/resource-logger) — log de chamadas de controller
- [archbase-error-handling](/docs/modulos/error-handling) — nível de log das exceções de API
