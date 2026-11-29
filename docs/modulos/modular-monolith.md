---
title: archbase-modular-monolith
sidebar_position: 20
---

# archbase-modular-monolith

Apoio a monólito modular: declaração de módulos com `@Module`, ordem de inicialização calculada pelas dependências,
ciclo de vida (`onStart`/`onStop`), eventos de integração em memória entre módulos, chamadas síncronas por um
gateway e regras ArchUnit de fronteira.

## Instalação

```xml
<dependency>
    <groupId>br.com.archbase</groupId>
    <artifactId>archbase-modular-monolith</artifactId>
    <version>4.0.0</version>
</dependency>
```

O módulo traz `archbase-domain-driven-design-spec`, `archbase-event-driven`, `archbase-architecture-rules`,
`spring-boot-starter`, `spring-boot-starter-actuator`, `spring-boot-starter-data-jpa`, Jackson 3
(`tools.jackson.core:jackson-databind`) e ArchUnit 1.4.2.

:::info Diferente dos outros módulos opcionais
A auto-configuração (`ModuleAutoConfiguration`) **liga por padrão**: basta o jar no classpath. Para desligar, use
`archbase.modulith.enabled=false`.
:::

## Propriedades

| Propriedade | Padrão | Efeito |
|---|---|---|
| `archbase.modulith.enabled` | `true` | `false` desliga a auto-configuração inteira |
| `archbase.modulith.validate-dependencies-on-startup` | `true` | Valida dependências ausentes e ciclos antes de iniciar os módulos |
| `archbase.modulith.event-bus.thread-pool-size` | `10` | Threads do `IntegrationEventBus` |
| `archbase.modulith.gateway.thread-pool-size` | `10` | Threads do `ModuleGateway` |
| `archbase.modulith.health-checks-enabled` | `true` | Registra o `ModuleHealthIndicator` (com o actuator no classpath) |
| `archbase.modulith.scan-packages` | vazio | **Sem efeito**: não é lida |
| `archbase.modulith.metrics-enabled` | `true` | **Sem efeito**: não há métricas |
| `archbase.modulith.event-bus.use-outbox` | `true` | **Sem efeito**: não é lida |
| `archbase.modulith.gateway.default-timeout-seconds` | `30` | **Sem efeito**: o timeout padrão é fixo em 30 s no código |

Beans registrados, todos substituíveis (`@ConditionalOnMissingBean`), exceto o listener:

| Bean | Tipo |
|---|---|
| `moduleRegistry` | `DefaultModuleRegistry` |
| `integrationEventBus` | `SimpleIntegrationEventBus("main", pool fixo, ObjectMapper)` |
| `moduleGateway` | `SimpleModuleGateway(registry, pool fixo)` |
| `modulithObjectMapper` | `tools.jackson.databind.ObjectMapper` (`JsonMapper` com `findAndAddModules`) |
| `moduleHealthIndicator` | `ModuleHealthIndicator`, com o actuator presente e `health-checks-enabled=true` |
| `moduleDiscoveryListener` | `ModuleAutoConfiguration.ModuleDiscoveryListener` (sempre) |

`@EnableModularMonolith` só faz `@Import(ModuleAutoConfiguration.class)`. Seus atributos (`basePackages`,
`validateDependenciesOnStartup`, `enableHealthChecks`, `enableMetrics`, `defaultCommunicationMode`) **não são
lidos**: configure pelas propriedades acima.

## Declarando módulos

`@Module` (`br.com.archbase.modulith.annotations.Module`) é meta-anotada com `@Component`, então a classe precisa
estar no component scan da aplicação. Atributos: `name` (obrigatório), `version` (`"1.0.0"`), `dependsOn` (nomes
de outros módulos), `description`, `enabled` (`true`) e `order` (`0`).

Como o nome coincide com `java.lang.Module`, importe a anotação explicitamente.

```java
import br.com.archbase.modulith.annotations.Module;
import br.com.archbase.modulith.communication.SimpleModuleGateway;
import br.com.archbase.modulith.core.ModuleContext;
import br.com.archbase.modulith.core.ModuleLifecycle;

@Module(name = "pedidos", dependsOn = {"clientes", "catalogo"})
public class PedidosModule implements ModuleLifecycle {

    @Override
    public void onStart(ModuleContext context) {
        context.getIntegrationEventBus()
                .subscribe(ClienteBloqueadoEvent.class, evento -> suspenderPedidos(evento.clienteId()));

        // registerHandler existe só na implementação, não na interface ModuleGateway
        ((SimpleModuleGateway) context.getModuleGateway())
                .registerHandler("pedidos", TotalDoCliente.class, req -> calcularTotal(req.clienteId()));
    }

    @Override
    public void onStop() {
        // libera recursos do módulo
    }

    @Override
    public boolean isHealthy() {
        return true;
    }
}
```

`ModuleLifecycle` tem quatro métodos, todos `default`: `onStart(ModuleContext)`, `onStop()`, `onError(Throwable)` e
`isHealthy()`. `ModuleContext` dá acesso ao descritor, ao registry, ao gateway, ao barramento de integração,
a `getBean(...)` do `ApplicationContext`, a atributos (`setAttribute`/`getAttribute`/`removeAttribute`) e a
`isModuleAvailable(nome)`.

## Ciclo de vida

![Ciclo de vida dos módulos: descoberta, validação, ordem topológica, onStart e onStop](/img/modulith-lifecycle.svg)

No `ContextRefreshedEvent` do próprio contexto, o `ModuleDiscoveryListener`:

1. registra um `ModuleDescriptor` por bean com `@Module`. Nome repetido lança `ModuleRegistrationException`;
2. com `validate-dependencies-on-startup=true`, chama `validateDependencies()`, que lança
   `ModuleDependencyException` para dependência não registrada ou ciclo;
3. calcula a ordem de subida (`getStartupOrder()`): só módulos com `enabled = true`, em ordem topológica por
   `dependsOn`; no empate, menor `order` e depois `name`;
4. inicia cada módulo: estado `STARTING`, `onStart(context)` se o bean implementa `ModuleLifecycle`, estado
   `STARTED`. Se `onStart` lança, o estado vira `FAILED`, `onError` é chamado e uma `ModuleException` é relançada —
   a subida da aplicação falha.

No fechamento do contexto (`ContextClosedEvent`), cada módulo em `STARTED` passa por `STOPPING`, `onStop()` e
`STOPPED`, na ordem inversa da subida (`getShutdownOrder()`). Exceção em `onStop` deixa o módulo `FAILED` e é só
logada; os demais continuam parando.

A validação confere apenas se a dependência está **registrada**. Um módulo que depende de outro com
`enabled = false` sobe normalmente, sem o dependente.

### Saúde

Com o actuator no classpath, `ModuleHealthIndicator` publica em `/actuator/health` o estado de cada módulo:

- `enabled = false`: saudável (`"Module is disabled"`);
- `STARTED`: saudável se `isHealthy()` devolve `true` (ou se o módulo não implementa `ModuleLifecycle`);
- qualquer outro estado (por exemplo `FAILED`): não saudável, e o indicador fica `DOWN`;
- nenhum módulo registrado: `UNKNOWN`.

## Eventos de integração

Eventos de integração são para comunicação **entre módulos**, diferentes dos eventos de domínio de um agregado.
Implementam `br.com.archbase.modulith.communication.contracts.IntegrationEvent` (estende `Serializable`).
Obrigatórios: `getAggregateId()` e `getAggregateType()`. Com default: `getEventId()` (UUID novo a cada chamada),
`getOccurredAt()` (`Instant.now()` a cada chamada), `getSourceModule()` (`null`), `getVersion()` (`1`) e
`getEventType()` (nome simples da classe).

```java
import br.com.archbase.modulith.communication.contracts.IntegrationEvent;

public record ClienteBloqueadoEvent(String clienteId) implements IntegrationEvent {
    @Override public String getAggregateId() { return clienteId; }
    @Override public String getAggregateType() { return "cliente"; }
    @Override public String getSourceModule() { return "clientes"; }
}
```

```java
integrationEventBus.publish(new ClienteBloqueadoEvent("42"));
```

Como `getEventId()` e `getOccurredAt()` padrão geram um valor novo a cada chamada, guarde-os em campos do record se
precisar de valores estáveis.

Comportamento de `SimpleIntegrationEventBus`:

- **`publish(evento)`**: entrega a cada assinante do tipo **exato** da classe do evento (não há entrega por
  supertipo), cada um numa tarefa do pool. A exceção do assinante é logada e descartada; quem publica não fica
  sabendo.
- **`subscribe(tipo, handler)`**: recebe todos os eventos do tipo.
- **`subscribe(tipo, sourceModule, handler)`**: recebe só os eventos cuja origem é `sourceModule`. A origem é
  `getSourceModule()` ou, se vier vazia, o atributo `sourceModule` da anotação `@IntegrationEvent`
  (`br.com.archbase.modulith.annotations`). Evento sem origem só chega a quem assinou sem `sourceModule`.
- **`publishReliably(evento, entityManager)`**: faz `persist` de um `OutboxEventRecord` (tabela `outbox_event`)
  com o JSON do evento e chama `publish` em seguida, **sem esperar o commit**.
- `publishAll`, `unsubscribe(tipo, handler)`, `unsubscribeAll(tipo)`.

:::warning Outbox sem relay
Nada lê a tabela `outbox_event`: `publishReliably` grava, mas não há processo que reenvie o que ficou lá. Além disso,
`OutboxEventRecord` é uma entidade aninhada em `SimpleIntegrationEventBus` (precisa estar no scan de entidades) e
usa a mesma tabela que o `OutboxEvent` do `archbase-event-driven` mapeia, com tipos diferentes (`timestamp` como
`Instant` aqui e `Long` lá). Não use os dois na mesma aplicação.
:::

## Gateway entre módulos

Para chamadas síncronas (pedido e resposta), o pedido implementa `ModuleRequest<R>` e o handler é
`ModuleRequestHandler<T, R>` (interface funcional), procurado pela classe **exata** do pedido.

```java
import br.com.archbase.modulith.communication.contracts.ModuleRequest;

public record TotalDoCliente(String clienteId) implements ModuleRequest<BigDecimal> {
}
```

```java
BigDecimal total = moduleGateway.execute("pedidos", new TotalDoCliente("42"));
```

| Método | Comportamento |
|---|---|
| `execute(modulo, request)` | Síncrono, timeout de 30 s |
| `execute(modulo, request, Duration)` | Síncrono, timeout informado |
| `executeAsync(...)` | Devolve `CompletableFuture` |
| `isModuleAvailable(nome)` | Registrado, habilitado e em `STARTED` |
| `waitForModule(nome, Duration)` | Espera o módulo ficar disponível |

Erros: `ModuleNotFoundException` (módulo indisponível), `ModuleRequestException` (sem handler ou falha
verificada), `ModuleRequestTimeoutException`. `RuntimeException` lançada pelo handler é relançada como está.

`registerHandler` e `unregisterHandler` existem só em `SimpleModuleGateway`, não na interface `ModuleGateway`.

## Regras ArchUnit

Pacote `br.com.archbase.modulith.rules`, métodos estáticos que devolvem `ArchRule`:

- **`ModuleBoundaryRules`**: `modulesShouldNotHaveCyclicDependencies(padraoDeSlice)`,
  `internalApisShouldResideInInternalPackages()`, `internalPackageClassesShouldNotBePublic()`,
  `moduleClassesShouldBeConfigurations()`, `moduleApisShouldBeInterfaces()`,
  `integrationEventsShouldBeImmutable()`, `modulesShouldNotAccessOtherModulesInternals(pacoteBase)` e
  `checkAll(classes, padrao)` (ciclos, `@InternalApi`, `@ModuleApi`, imutabilidade).
- **`ModuleDependencyRules`**: `moduleShouldNotDependOn`, `moduleShouldOnlyDependOn`,
  `modulesShouldHaveAcyclicDependencies` e o builder
  `forModules(base).forbid(a, b).allow(a, b...).check(classes)`.
- **`IntegrationEventRules`**: implementar `IntegrationEvent`, ser serializável, ser imutável, nome `*Event`,
  pacotes permitidos.

```java
import com.tngtech.archunit.core.domain.JavaClasses;
import com.tngtech.archunit.core.importer.ClassFileImporter;
import br.com.archbase.modulith.rules.ModuleBoundaryRules;

JavaClasses classes = new ClassFileImporter().importPackages("com.acme.app");
ModuleBoundaryRules.modulesShouldNotHaveCyclicDependencies("com.acme.app.modules.(*)..").check(classes);
ModuleBoundaryRules.modulesShouldNotAccessOtherModulesInternals("com.acme.app.modules").check(classes);
```

- `moduleClassesShouldBeConfigurations()` aceita a meta-anotação: uma classe só com `@Module` é componente e passa.
- `modulesShouldNotAccessOtherModulesInternals(base)` considera módulo o primeiro segmento de pacote depois de
  `base` e só acusa acesso ao `..internal..` de **outro** módulo.

:::note ArchUnit 1.4.2
Até a 3.5.1 o módulo declarava ArchUnit 1.0.1, que não lê bytecode Java 25: as regras falhavam com
"failed to check any classes" ou, com `allowEmptyShould`, passavam sem examinar nada. Com 1.4.2 elas examinam as
classes de fato — ao atualizar, podem aparecer violações que antes passavam despercebidas.
:::

## Anotações que não são lidas em tempo de execução

Só `dependsOn` de `@Module` entra no grafo de dependências. Não têm efeito em tempo de execução:

- `@ModuleDependency` / `@ModuleDependencies`;
- os atributos de `@IntegrationEvent` além de `sourceModule` (`reliable`, `retentionMinutes` etc.);
- `@InternalApi.severity`.

`@InternalApi` e `@ModuleApi` servem às regras ArchUnit acima.

## Veja também

- [archbase-event-driven](./event-driven.md): barramentos CQRS dentro de um módulo e o `OutboxEvent`.
- [archbase-architecture-rules](./architecture-rules.md): regras gerais de arquitetura.
