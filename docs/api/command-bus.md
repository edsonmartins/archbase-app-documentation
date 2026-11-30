---
title: CommandBus
sidebar_position: 2
---

# CommandBus

Barramento de comandos do `archbase-event-driven`: recebe um comando, passa pela cadeia de middlewares e chama o
handler registrado para a classe do comando. É **em memória e síncrono**: roda na thread de quem despachou, sem
fila, sem retry e sem transação em volta.

![Pipeline de despacho do CommandBus e do QueryBus](/img/cqrs-dispatch-pipeline.svg)

## Contrato

```java
package br.com.archbase.event.driven.spec.command.contracts;

public interface CommandBus {
    <R> R dispatch(Command<R> command);
}

public interface Command<R> extends Message<R> { }

public interface CommandHandler<C extends Command<R>, R> extends MessageHandler<C, R> {
    R handle(C command);
}
```

O único método é `dispatch`. Não existe `dispatchAsync` nem registro manual de handler pelo barramento.

## Ativando

O módulo não está em nenhum starter e não tem auto-configuração:

```xml
<dependency>
    <groupId>br.com.archbase</groupId>
    <artifactId>archbase-event-driven</artifactId>
    <version>4.1.0</version>
</dependency>
```

```java
import br.com.archbase.event.driven.bus.spring.MessageBusSpringConfiguration;
import br.com.archbase.event.driven.spec.annotations.HandlerScan;

@Configuration
@Import(MessageBusSpringConfiguration.class)
@HandlerScan(basePackages = "com.exemplo.application.handler")
public class BarramentoConfig {
}
```

`MessageBusSpringConfiguration` registra os beans `getCommandBus` (`SimpleCommandBus`) e `getQueryBus`
(`SimpleQueryBus`). Não registra `EventBus`. Não há propriedades `archbase.*` para o módulo.

## Comando e handler

```java
import br.com.archbase.event.driven.spec.command.contracts.Command;

public record CriarPedidoCommand(String clienteId, List<ItemCommand> itens) implements Command<String> {
    public record ItemCommand(String produtoId, String descricao, BigDecimal preco, int quantidade) { }
}
```

```java
import br.com.archbase.event.driven.spec.annotations.CommandMapping;
import br.com.archbase.event.driven.spec.command.contracts.CommandHandler;

// Não é @Component: o barramento cria uma instância nova por despacho
@CommandMapping(CriarPedidoCommand.class)
public class CriarPedidoHandler implements CommandHandler<CriarPedidoCommand, String> {

    private final PedidoService pedidos;

    public CriarPedidoHandler(PedidoService pedidos) {   // injeção por construtor funciona
        this.pedidos = pedidos;
    }

    @Override
    public String handle(CriarPedidoCommand command) {
        return pedidos.criar(command);   // o serviço é @Transactional
    }
}
```

Como o handler é encontrado:

- `SpringAutoScanHandlerFactory` junta os `basePackages` de todos os beans anotados com `@HandlerScan` e procura, com
  Reflections, implementações de `CommandHandler` e `QueryHandler`.
- Handler com `@CommandMapping(X.class)` (repetível) é registrado para o nome de `X`. Também é registrado o handler
  com um método público cujo primeiro parâmetro é um tipo anotado com `@DomainCommand`.
- O despacho procura pelo **nome exato** da classe do comando (`getClass().getName()`): subclasse não casa. Sem handler,
  `NoHandlerFoundException` (`RuntimeException`).
- A cada despacho o handler é criado por `AutowireCapableBeanFactory.createBean(classe)`: tem injeção de
  dependências, mas não é o singleton do contexto. Não guarde estado nele e não o anote com `@Component`.

:::caution Anotações que não são lidas
`@CommandHandler` e `@QueryHandler` de **método** (pacote `br.com.archbase.event.driven.spec.annotations`) não são
lidas por nada. O handler é a classe que implementa a interface `CommandHandler`, com `@CommandMapping`.
:::

## Despachando

```java
@RestController
@RequestMapping("/api/v1/pedidos")
@ArchbaseResource(value = "PEDIDO", description = "Pedidos")
public class PedidoController {

    private final CommandBus commandBus;

    public PedidoController(CommandBus commandBus) {
        this.commandBus = commandBus;
    }

    @PostMapping
    @HasPermission(action = "CREATE", description = "Criar pedido")
    public ResponseEntity<String> criar(@RequestBody CriarPedidoCommand command) {
        String pedidoId = commandBus.dispatch(command);
        return ResponseEntity.status(HttpStatus.CREATED).body(pedidoId);
    }

    @PostMapping("/{id}/confirmar")
    @HasPermission(action = "CONFIRM", description = "Confirmar pedido")
    public ResponseEntity<Void> confirmar(@PathVariable String id) {
        commandBus.dispatch(new ConfirmarPedidoCommand(id));
        return ResponseEntity.noContent().build();
    }
}
```

A exceção do handler sobe pelo `dispatch` sem alteração (passando pelos middlewares, que a registram e relançam).

## Comando sem resultado

Use `Void` e devolva `null`:

```java
public record ConfirmarPedidoCommand(String pedidoId) implements Command<Void> { }

@CommandMapping(ConfirmarPedidoCommand.class)
public class ConfirmarPedidoHandler implements CommandHandler<ConfirmarPedidoCommand, Void> {

    private final ConfirmarPedidoService servico;

    public ConfirmarPedidoHandler(ConfirmarPedidoService servico) {
        this.servico = servico;
    }

    @Override
    public Void handle(ConfirmarPedidoCommand command) {
        servico.confirmar(command.pedidoId());
        return null;
    }
}
```

## Validação do comando

O barramento não valida nada. Valide no handler (ou num middleware próprio) com um validador fluente:

```java
public class CriarPedidoValidator extends AbstractArchbaseValidator<CriarPedidoCommand> {
    @Override
    public void rules() {
        ruleFor(CriarPedidoCommand::clienteId)
            .must(Objects::nonNull)
            .withMessage("Cliente é obrigatório")
            .withFieldName("clienteId");

        ruleFor(CriarPedidoCommand::itens)
            .must(itens -> itens != null && !itens.isEmpty())
            .withMessage("Pedido deve ter ao menos um item")
            .withFieldName("itens");
    }
}

// no handler
ArchbaseValidationResult resultado = new CriarPedidoValidator().validate(command);
if (!resultado.isValid()) {
    throw new IllegalArgumentException(resultado.getErrors().toString());
}
```

## Middlewares

O padrão (`DefaultMiddlewareConfig`) é `[MetricsMiddleware, LoggingMiddleware]`, nos dois barramentos:

| Middleware | Faz |
|------------|-----|
| `MetricsMiddleware` | Com o Micrometer no classpath: contadores `archbase.command.success`, `.dispatched`, `.error` (tag `exception`) e o timer `archbase.command.duration` (tag `status`), com as tags `type` e `message`. Usa o `Metrics.globalRegistry`, onde o Spring Boot registra o seu. Sem Micrometer, só repassa |
| `LoggingMiddleware` | INFO: tipo e classe da mensagem recebida e tratada. DEBUG: `toString()` da mensagem e do resultado. ERROR: a falha, sem o conteúdo, e relança |

Para trocar a cadeia, declare uma classe `@Configuration` que implemente `MiddlewareConfig`. O
`MessageBusSpringConfiguration` procura entre os beans `@Configuration`:

```java
import br.com.archbase.event.driven.bus.middleware.logging.LoggingMiddleware;
import br.com.archbase.event.driven.bus.middleware.metrics.MetricsMiddleware;
import br.com.archbase.event.driven.spec.message.contracts.Message;
import br.com.archbase.event.driven.spec.middleware.contracts.Middleware;
import br.com.archbase.event.driven.spec.middleware.contracts.NextMiddlewareFunction;
import br.com.archbase.event.driven.spec.spring.contracts.MiddlewareConfig;

@Configuration
public class BarramentoMiddlewareConfig implements MiddlewareConfig {

    @Override
    public List<Middleware> getCommandMiddlewarePipeline() {
        return List.of(new MetricsMiddleware(), new LoggingMiddleware(), new TempoDeExecucaoMiddleware());
    }

    @Override
    public List<Middleware> getQueryMiddlewarePipeline() {
        return List.of(new MetricsMiddleware(), new LoggingMiddleware());
    }
}

public class TempoDeExecucaoMiddleware implements Middleware {

    private static final Logger log = LoggerFactory.getLogger(TempoDeExecucaoMiddleware.class);

    @Override
    public <R> R handle(Message<R> message, NextMiddlewareFunction<Message<R>, R> next) {
        long inicio = System.nanoTime();
        try {
            return next.call(message);
        } finally {
            log.debug("{} em {} ms", message.getClass().getSimpleName(), (System.nanoTime() - inicio) / 1_000_000);
        }
    }
}
```

A cadeia roda na ordem da lista e chama o handler no fim. `@Order` não tem efeito: o que vale é a lista.

## Testando

Sem Spring, o barramento é montado à mão:

```java
BeanFactory beanFactory = new BeanFactory() {
    @Override
    @SuppressWarnings("unchecked")
    public <R> R createBean(Class<R> classe) {
        return (R) new CriarPedidoHandler(pedidoServiceDeTeste);
    }
};
AutoScanHandlerFactory fabrica = new AutoScanHandlerFactory(beanFactory);
fabrica.scanAndRegisterHandlers("com.exemplo.application.handler");
CommandBus bus = new SimpleCommandBus(fabrica, List.of());
```

`br.com.archbase.event.driven.bus.autoscan.BeanFactory` (um método, `createBean(Class)`) é quem cria a instância do
handler; no Spring, o `SpringAutoScanHandlerFactory` passa uma implementação que delega ao
`AutowireCapableBeanFactory`. No exemplo, ela devolve o handler montado com as dependências de teste.

## Próximos passos

- [archbase-event-driven](/docs/modulos/event-driven) - Módulo completo, inclusive `QueryBus`
- [Implementando CQRS](/docs/guias/implementing-cqrs) - Guia completo
- [EventBus](/docs/api/event-bus) - Eventos
