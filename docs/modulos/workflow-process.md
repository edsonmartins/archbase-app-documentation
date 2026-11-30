---
title: archbase-workflow-process
sidebar_position: 13
---

# archbase-workflow-process

O módulo **archbase-workflow-process** é um motor de fluxos de trabalho em Java puro: você escreve unidades de trabalho
(`Work`) e as combina em fluxos sequenciais, paralelos, condicionais e de repetição.

É uma biblioteca, não um serviço. Não há auto-configuração, bean do Spring nem propriedade `archbase.*`: a única
dependência do módulo é o `slf4j-api`. Também não há persistência, histórico de execuções nem monitoramento — o
resultado de uma execução é o `WorkReport` devolvido pela chamada, e nada mais fica registrado.

## Instalação

```xml
<dependency>
    <groupId>br.com.archbase</groupId>
    <artifactId>archbase-workflow-process</artifactId>
    <version>4.1.1</version>
</dependency>
```

Os tipos ficam em três pacotes:

| Pacote | Tipos |
|--------|-------|
| `br.com.archbase.workflow.process.contracts` | `Work`, `WorkFlow`, `WorkContext`, `WorkReport`, `WorkReportPredicate`, `WorkStatus`, `WorkFlowEngine` |
| `br.com.archbase.workflow.process.flows` | `SequentialFlow`, `ParallelFlow`, `ConditionalFlow`, `RepeatFlow`, `ParallelFlowReport`, `ResultData`, `NoOpWork` |
| `br.com.archbase.workflow.process.engine` | `WorkFlowEngineBuilder`, `SimpleWorkReport` |

---

## Visão geral

![Os quatro fluxos: sequencial, paralelo, condicional e repetição](/img/workflow-flows.svg)

`WorkFlow` estende `Work`, então qualquer fluxo pode ser usado como passo de outro fluxo. O `WorkFlowEngine` não
orquestra nada por conta própria: `run(workFlow, workContext)` registra o nome do fluxo em log (INFO) e chama
`workFlow.execute(workContext)`.

---

## Interface Work

```java
public interface Work {
    default String getName() {
        return UUID.randomUUID().toString();
    }

    WorkReport execute(WorkContext workContext);
}
```

O framework espera que cada implementação:

- capture as próprias exceções e devolva `WorkStatus.FAILED` no `WorkReport`. **Nenhum fluxo captura exceção**: uma
  exceção lançada por um `Work` atravessa o fluxo e chega a quem chamou `run()` (no `ParallelFlow`, embrulhada em
  `RuntimeException`);
- termine em tempo finito — não há timeout.

O nome é usado só em mensagens de log; o framework não verifica se é único.

### Implementando um Work

```java
import br.com.archbase.workflow.process.contracts.Work;
import br.com.archbase.workflow.process.contracts.WorkContext;
import br.com.archbase.workflow.process.contracts.WorkReport;
import br.com.archbase.workflow.process.contracts.WorkStatus;
import br.com.archbase.workflow.process.engine.SimpleWorkReport;
import br.com.archbase.workflow.process.flows.ResultData;

public class ImprimirMensagemWork implements Work {

    private final String mensagem;

    public ImprimirMensagemWork(String mensagem) {
        this.mensagem = mensagem;
    }

    @Override
    public String getName() {
        return "imprimir: " + mensagem;
    }

    @Override
    public WorkReport execute(WorkContext context) {
        try {
            System.out.println(mensagem);
            return SimpleWorkReport.of(WorkStatus.COMPLETED, context, ResultData.of(mensagem));
        } catch (Exception e) {
            // a variante com erro recebe status, contexto, Throwable e ResultData
            return SimpleWorkReport.of(WorkStatus.FAILED, context, e, null);
        }
    }
}
```

`SimpleWorkReport.of` tem duas formas: `of(status, context, resultData)` e `of(status, context, error, resultData)`.
O resultado de um passo fica em `report.getResultData().getResult()`.

---

## WorkContext

Mapa compartilhado entre os passos (internamente um `ConcurrentHashMap`):

```java
WorkContext context = new WorkContext();
context.put("pedidoId", "123e4567-e89b-12d3-a456-426614174000");
context.put("tentativas", 3);

String pedidoId = (String) context.get("pedidoId");   // Object: faça o cast
if (context.has("tentativas")) {
    int tentativas = (int) context.get("tentativas");
}

// um passo grava, o seguinte lê
context.put("resultadoEtapa1", dado);
```

A API é `put`, `get`, `has` e `getEntrySet`. Como o mapa não aceita `null`, `put(chave, null)` lança
`NullPointerException`. As constantes `WorkContext.INITIAL_DATA` e `WorkContext.LAST_ERROR` existem como nomes de chave
sugeridos, mas o framework não lê nem grava nelas.

Todos os passos — inclusive os de um `ParallelFlow`, em threads diferentes — recebem a **mesma** instância de
`WorkContext`. O mapa é seguro para acesso concorrente; os objetos que você coloca nele, não necessariamente.

---

## Tipos de fluxo

Todos os builders começam por um método estático e aceitam `named(...)` como primeiro passo opcional (sem ele, o nome é
um UUID). Os exemplos usam os builders pela classe; com `import static` fica `aNewSequentialFlow()` etc.

### SequentialFlow

Executa os passos em ordem, na thread de quem chamou. Se um passo devolver `FAILED`, os seguintes são ignorados e o
fluxo devolve o relatório desse passo; caso contrário, devolve o relatório do último passo.

```java
SequentialFlow fluxo = SequentialFlow.Builder.aNewSequentialFlow()
        .named("imprimir mensagem completa")
        .execute(new ImprimirMensagemWork("Vasco"))
        .then(new ImprimirMensagemWork("é"))
        .then(new ImprimirMensagemWork("gigante!"))
        .build();
```

`execute` e `then` também aceitam `List<Work>`.

### ParallelFlow

Submete todos os passos a um `ExecutorService` com `invokeAll` e espera todos terminarem.

```java
ExecutorService executor = Executors.newFixedThreadPool(3);

ParallelFlow fluxo = ParallelFlow.Builder.aNewParallelFlow()
        .named("imprimir em paralelo")
        .execute(new ImprimirMensagemWork("Olá"), new ImprimirMensagemWork("Mundo"))
        .with(executor)
        .build();

// ... executar ...

executor.shutdown();   // o ciclo de vida do executor é do chamador
```

`execute` devolve um `ParallelFlowReport`:

- `getStatus()` é `FAILED` se algum passo falhou, senão `COMPLETED`;
- `getError()` é o primeiro erro encontrado entre os relatórios;
- `getReports()` traz os relatórios individuais, **sem ordem garantida** (são reunidos a partir de um `HashMap`);
- `getResultData()` é sempre `null`.

`with(executor)` é passo obrigatório do builder. Uma exceção lançada dentro de um passo vira `RuntimeException`
("Incapaz de executar a unidade de trabalho ...") — não um relatório `FAILED`.

### ConditionalFlow

Executa um passo inicial, aplica o predicado ao relatório dele e escolhe o próximo passo:

```java
ConditionalFlow fluxo = ConditionalFlow.Builder.aNewConditionalFlow()
        .named("fluxo condicional")
        .execute(new ImprimirMensagemWork("Processando..."))
        .when(WorkReportPredicate.COMPLETED)
        .then(new ImprimirMensagemWork("Sucesso!"))
        .otherwise(new ImprimirMensagemWork("Falha!"))   // opcional
        .build();
```

`otherwise` é opcional: sem ele, quando o predicado é falso, o fluxo devolve o relatório do passo inicial. Com ele,
devolve o relatório do ramo executado.

### RepeatFlow

Executa o passo num laço `do { ... } while (predicado)`: roda **ao menos uma vez** e repete **enquanto** o predicado for
verdadeiro.

```java
// exatamente 3 execuções
RepeatFlow tresVezes = RepeatFlow.Builder.aNewRepeatFlow()
        .named("repetir 3 vezes")
        .repeat(work)
        .times(3)
        .build();

// repete ENQUANTO o relatório for COMPLETED; para no primeiro FAILED
RepeatFlow enquantoDerCerto = RepeatFlow.Builder.aNewRepeatFlow()
        .named("repetir enquanto completar")
        .repeat(work)
        .until(WorkReportPredicate.COMPLETED)
        .build();

// repete até dar certo: passe a condição de continuar, não a de parar
RepeatFlow ateDarCerto = RepeatFlow.Builder.aNewRepeatFlow()
        .named("tentar até completar")
        .repeat(work)
        .until(WorkReportPredicate.FAILED)
        .build();
```

:::warning `until` significa "enquanto"
Apesar do nome, `until(p)` continua repetindo **enquanto** `p` for verdadeiro. `until(WorkReportPredicate.ALWAYS_TRUE)`
nunca termina. Não há limite de tentativas nem intervalo entre execuções: para "tentar até N vezes, esperando entre
elas", escreva o `Work` ou o predicado para isso.
:::

`times(n)` usa `WorkReportPredicate.TimesPredicate`, que conta as execuções; com `n` menor que 1 o laço não para. O
fluxo devolve o relatório da última execução.

---

## WorkReportPredicate

Interface funcional com um método, `boolean apply(WorkReport report)`, e quatro constantes:

| Constante | Verdadeiro quando |
|-----------|-------------------|
| `ALWAYS_TRUE` | sempre |
| `ALWAYS_FALSE` | nunca |
| `COMPLETED` | `report.getStatus() == COMPLETED` |
| `FAILED` | `report.getStatus() == FAILED` |

Predicados próprios são lambdas:

```java
WorkReportPredicate temErro = report -> report.getError() != null;
```

Não há `and`, `or` ou `negate`: para compor, escreva a lambda
(`report -> WorkReportPredicate.COMPLETED.apply(report) && temErro.apply(report)`).

---

## WorkFlowEngine

```java
WorkFlowEngine engine = WorkFlowEngineBuilder.aNewWorkFlowEngine().build();

WorkReport report = engine.run(fluxo, new WorkContext());

if (report.getStatus() == WorkStatus.COMPLETED) {
    System.out.println("Fluxo concluído");
} else {
    System.err.println("Fluxo falhou: " + report.getError());
}
```

O engine não guarda estado: pode ser criado uma vez e reutilizado. Para usá-lo por injeção, declare o `@Bean` você
mesmo.

---

## Exemplo completo

1. Imprime "Vasco" três vezes.
2. Imprime "Olá" e "Mundo" em paralelo.
3. Se os dois completarem, imprime "ok"; senão, "nok".

```java
import br.com.archbase.workflow.process.contracts.*;
import br.com.archbase.workflow.process.engine.WorkFlowEngineBuilder;

import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

import static br.com.archbase.workflow.process.flows.ConditionalFlow.Builder.aNewConditionalFlow;
import static br.com.archbase.workflow.process.flows.ParallelFlow.Builder.aNewParallelFlow;
import static br.com.archbase.workflow.process.flows.RepeatFlow.Builder.aNewRepeatFlow;
import static br.com.archbase.workflow.process.flows.SequentialFlow.Builder.aNewSequentialFlow;

ExecutorService executor = Executors.newFixedThreadPool(2);
try {
    WorkFlow fluxo = aNewSequentialFlow()
            .execute(aNewRepeatFlow()
                    .named("imprimindo Vasco 3 vezes")
                    .repeat(new ImprimirMensagemWork("Vasco"))
                    .times(3)
                    .build())
            .then(aNewConditionalFlow()
                    .execute(aNewParallelFlow()
                            .named("imprimindo 'Olá' e 'Mundo' em paralelo")
                            .execute(new ImprimirMensagemWork("Olá"), new ImprimirMensagemWork("Mundo"))
                            .with(executor)
                            .build())
                    .when(WorkReportPredicate.COMPLETED)
                    .then(new ImprimirMensagemWork("ok"))
                    .otherwise(new ImprimirMensagemWork("nok"))
                    .build())
            .build();

    WorkReport report = WorkFlowEngineBuilder.aNewWorkFlowEngine().build()
            .run(fluxo, new WorkContext());
    System.out.println("Status final: " + report.getStatus());
} finally {
    executor.shutdown();
}
```

Saída (a ordem de "Olá" e "Mundo" depende do agendamento das threads):

```text
Vasco
Vasco
Vasco
Olá
Mundo
ok
Status final: COMPLETED
```

---

## WorkStatus

| Status | Uso |
|--------|-----|
| `COMPLETED` | o passo terminou com sucesso |
| `FAILED` | o passo falhou; interrompe o `SequentialFlow` e torna `FAILED` o `ParallelFlowReport` |
| `STARTED` | existe no enum, mas nenhum fluxo do framework o produz ou consulta |

---

## Fluxos personalizados

Implemente `WorkFlow` diretamente. `AbstractWorkFlow`, base dos fluxos prontos, é package-private e não pode ser
estendida fora do pacote do framework.

```java
public class FluxoComTimeout implements WorkFlow {

    private final Work passo;
    private final Duration limite;

    public FluxoComTimeout(Work passo, Duration limite) {
        this.passo = passo;
        this.limite = limite;
    }

    @Override
    public String getName() {
        return "timeout(" + passo.getName() + ")";
    }

    @Override
    public WorkReport execute(WorkContext context) {
        try {
            return CompletableFuture.supplyAsync(() -> passo.execute(context))
                    .get(limite.toMillis(), TimeUnit.MILLISECONDS);
        } catch (Exception e) {
            return SimpleWorkReport.of(WorkStatus.FAILED, context, e, null);
        }
    }
}
```

Como o engine e os fluxos trabalham só com as interfaces, um fluxo próprio pode ser passo de qualquer fluxo pronto.

---

## Boas práticas

| Prática | Por quê |
|---------|---------|
| Capture exceções dentro do `Work` | nenhum fluxo as captura; sem isso, `SequentialFlow` e `ConditionalFlow` não chegam a ver um `FAILED` |
| Encerre o `ExecutorService` | o `ParallelFlow` não o fecha |
| Cuidado com estado mutável no `WorkContext` | passos paralelos compartilham a mesma instância |
| Leia `until` como "enquanto" | o erro mais comum é passar a condição de parada |
| Dê nomes aos fluxos | o nome aparece nos logs do engine e do `SequentialFlow` |

---

## Próximos passos

- [Event-Driven](/docs/modulos/event-driven) - CQRS e Event Bus
- [Validation](/docs/modulos/validation) - Validação de regras
