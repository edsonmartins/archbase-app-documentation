---
title: Estrutura do Projeto
sidebar_position: 3
---

# Estrutura do Projeto

O Archbase não impõe uma estrutura de pacotes, mas favorece a **arquitetura hexagonal** (portas e adaptadores), que
isola o domínio dos detalhes técnicos. O próprio `archbase-security` segue esse desenho: `domain/entity` (modelo de
domínio), `usecase` (portas de entrada), `service` (implementação dos casos de uso), `adapter/port` (portas de
saída), `adapter` (adaptadores de persistência), `persistence` (entidades JPA), `repository` (repositórios JPA) e
`controller` (REST).

![Estrutura de pacotes hexagonal](/img/hexagonal-project-structure.svg)

## Organização de pacotes

### domain/ - núcleo do negócio

Agregados, entidades, objetos de valor, especificações e regras. **Não depende de nenhuma outra camada** e não
conhece JPA.

```
domain/
├── model/                     # Agregados e entidades de domínio
│   ├── Pedido.java            # extends DomainAggregatorBase<Pedido>
│   └── ItemPedido.java        # extends DomainEntityBase<Pedido>
├── valueobject/               # Objetos de valor próprios
│   └── Dinheiro.java
└── specification/             # Regras em memória
    └── PedidoAprovavel.java   # implements AbstractArchbaseSpecification<Pedido>
```

### application/ - casos de uso e portas

```
application/
├── port/
│   ├── in/                    # Portas de entrada (casos de uso)
│   │   └── PedidoUseCase.java
│   └── out/                   # Portas de saída
│       └── PedidoPersistencePort.java
├── service/                   # Implementação dos casos de uso
│   └── PedidoService.java
├── command/                   # Comandos e handlers (archbase-event-driven, opcional)
│   ├── CriarPedidoCommand.java
│   └── CriarPedidoHandler.java
└── dto/
    └── PedidoDto.java
```

### adapter/ - adaptadores

```
adapter/
├── in/
│   └── rest/
│       └── PedidoController.java          # @RestController + @HasPermission
└── out/
    └── persistence/
        ├── PedidoEntity.java              # extends TenantPersistenceEntityBase, fromDomain/toDomain
        ├── ItemPedidoEntity.java
        ├── PedidoJpaRepository.java       # extends ArchbaseCommonJpaRepository<PedidoEntity, String, Long>
        └── PedidoPersistenceAdapter.java  # implements PedidoPersistencePort
```

### config/ - configurações

```
config/
├── SegurancaConfig.java       # opcional: CustomSecurityConfiguration
└── BarramentoConfig.java      # opcional: @Import(MessageBusSpringConfiguration.class) + @HandlerScan
```

Com a classe principal na raiz dessa estrutura, as entidades e os repositórios de `...adapter.out.persistence` são
encontrados sozinhos; `archbase.app.jpa.entities` e `archbase.app.jpa.repositories` só são precisas se ficarem fora
dela.

:::tip Projeto simples
Para CRUD sem modelo de domínio separado, a estrutura do [Quick Start](/docs/getting-started/quick-start)
(`domain`, `repository`, `service`, `controller`) com a entidade JPA no papel de modelo é suficiente. A separação
domínio/persistência compensa quando as regras de negócio crescem.
:::

## Responsabilidades de cada camada

### Domínio

O modelo de domínio não tem anotação JPA. `DomainAggregatorBase` e `DomainEntityBase` dão id
(`ArchbaseIdentifier`), campos de auditoria e o método abstrato `validate()`.

```java
import br.com.archbase.ddd.domain.annotations.DomainAggregateRoot;
import br.com.archbase.ddd.domain.base.DomainAggregatorBase;
import br.com.archbase.validation.fluentvalidator.AbstractArchbaseValidator;
import br.com.archbase.validation.fluentvalidator.context.ArchbaseValidationResult;

import static br.com.archbase.validation.fluentvalidator.predicate.LogicalPredicate.not;
import static br.com.archbase.validation.fluentvalidator.predicate.StringPredicate.stringEmptyOrNull;

@DomainAggregateRoot
public class Pedido extends DomainAggregatorBase<Pedido> {

    private String clienteId;
    private StatusPedido status = StatusPedido.CRIADO;

    public Pedido(String clienteId) {
        this.clienteId = clienteId;
    }

    public void confirmar() {
        if (status != StatusPedido.CRIADO) {
            throw new IllegalStateException("Só pedido criado pode ser confirmado");
        }
        this.status = StatusPedido.CONFIRMADO;
    }

    public String getClienteId() { return clienteId; }
    public StatusPedido getStatus() { return status; }

    @Override
    public ArchbaseValidationResult validate() {
        return new Validator().validate(this);
    }

    static class Validator extends AbstractArchbaseValidator<Pedido> {
        @Override
        public void rules() {
            ruleFor(Pedido::getClienteId)
                .must(not(stringEmptyOrNull()))
                .withMessage("Cliente é obrigatório")
                .withFieldName("clienteId");
        }
    }
}
```

Evite o contrário: um serviço que muda o estado do pedido diretamente (um `setStatus` chamado de fora) espalha a
regra "só pedido criado pode ser confirmado" por quem quer que confirme pedidos. A regra mora em `Pedido.confirmar()`.

### Aplicação

Orquestra o caso de uso: carrega pela porta de saída, chama o domínio, grava.

```java
public interface PedidoPersistencePort {
    Optional<Pedido> buscar(String id);
    Pedido salvar(Pedido pedido);
}

@Service
public class PedidoService implements PedidoUseCase {

    private final PedidoPersistencePort persistencia;

    public PedidoService(PedidoPersistencePort persistencia) {
        this.persistencia = persistencia;
    }

    @Override
    @Transactional
    public void confirmar(String pedidoId) {
        Pedido pedido = persistencia.buscar(pedidoId)
                .orElseThrow(() -> new NoSuchElementException("Pedido não encontrado"));
        pedido.confirmar();
        persistencia.salvar(pedido);
    }
}
```

### Adaptadores

O adaptador de saída implementa a porta e converte entre modelo de domínio e entidade JPA, como fazem
`ResourcePersistenceAdapter` e `ResourceEntity.fromDomain/toDomain` no `archbase-security`.

```java
@Component
public class PedidoPersistenceAdapter implements PedidoPersistencePort {

    private final PedidoJpaRepository repository;

    public PedidoPersistenceAdapter(PedidoJpaRepository repository) {
        this.repository = repository;
    }

    @Override
    public Optional<Pedido> buscar(String id) {
        return repository.findById(id).map(PedidoEntity::toDomain);
    }

    @Override
    public Pedido salvar(Pedido pedido) {
        return repository.save(PedidoEntity.fromDomain(pedido)).toDomain();
    }
}
```

O adaptador de entrada é o controller. A permissão vai no **método**:

```java
@RestController
@RequestMapping("/api/pedidos")
@ArchbaseResource(value = "PEDIDO", description = "Pedidos")
public class PedidoController {

    private final PedidoUseCase pedidos;

    public PedidoController(PedidoUseCase pedidos) {
        this.pedidos = pedidos;
    }

    @PostMapping("/{id}/confirmar")
    @HasPermission(action = "CONFIRM", description = "Confirmar pedido")
    public ResponseEntity<Void> confirmar(@PathVariable String id) {
        pedidos.confirmar(id);
        return ResponseEntity.noContent().build();
    }
}
```

Quem prefere CQRS troca a chamada ao caso de uso por `commandBus.dispatch(new ConfirmarPedido(id))`; os
barramentos do `archbase-event-driven` são em memória e síncronos (ver [CommandBus](/docs/api/command-bus)).

## Regras de dependência

As dependências apontam **para o domínio**:

| Camada | Pode depender de |
|--------|------------------|
| **Domínio** | Ninguém |
| **Aplicação (portas e serviços)** | Domínio |
| **Adaptadores** | Aplicação e domínio |

O caminho de uma requisição (controller → porta de entrada → serviço → domínio → porta de saída → adaptador →
repositório JPA) está numerado no diagrama da [arquitetura hexagonal](/docs/intro#arquitetura).

### Verificando as regras em teste

Declare as camadas com as anotações de `archbase-architecture` no `package-info.java` e verifique com
`archbase-architecture-rules` (dependência de teste). Sem a verificação, as anotações são só documentação.

```java
// src/main/java/com/exemplo/application/port/in/package-info.java
@PrimaryPort
package com.exemplo.application.port.in;

import br.com.archbase.hexagonal.PrimaryPort;
```

```java
class ArquiteturaTest {

    @Test
    void segueAArquiteturaHexagonal() {
        ArchbaseArchitectureRules.forNamespace("com.exemplo")
            .withDddRules()
            .withArchitectureStyleRules(ArchbaseArchitectureRules.ArchitectureStyle.HEXAGONAL)
            .checkAll(true)
            .check();
    }
}
```

As anotações hexagonais são `@Application`, `@PrimaryPort`, `@SecondaryPort`, `@PrimaryAdapter` e
`@SecondaryAdapter` (pacote `br.com.archbase.hexagonal`). A regra `HEXAGONAL` acusa aplicação ou porta que dependa de
adaptador, e adaptador primário que dependa de secundário (ou o contrário). Tipo sem anotação na cadeia de pacotes é
ignorado.

## Convenções de nomenclatura

| Tipo | Convenção | Exemplo |
|------|-----------|---------|
| Agregado / entidade de domínio | Nome do negócio | `Pedido`, `ItemPedido` |
| Entidade JPA (com modelo separado) | Sufixo `Entity` | `PedidoEntity` |
| Objeto de valor | Conceito do domínio | `CPF`, `Dinheiro` |
| Repositório | Sufixo `Repository` | `PedidoJpaRepository` |
| Porta | Sufixo `UseCase` / `Port` | `PedidoUseCase`, `PedidoPersistencePort` |
| Adaptador | Sufixo `Adapter` | `PedidoPersistenceAdapter` |
| Comando / consulta | Verbo no infinitivo | `CriarPedidoCommand`, `BuscarPedido` |
| Handler | Sufixo `Handler` | `CriarPedidoHandler` |
| Controller | Sufixo `Controller` | `PedidoController` |
| DTO | Sufixo `Dto`/`DTO` | `PedidoDto` |

`withSpringRules()` e `withNamingRules()` do `archbase-architecture-rules` verificam parte dessas convenções
(sufixos `Controller`, `Service`, `Repository`; DTO em `..dto..` terminando em `DTO`/`Dto`; nada terminando em `Impl`).

## Multi-tenancy

Entidades JPA estendem `TenantPersistenceEntityBase` (coluna `TENANT_ID` com `@TenantId`, preenchida e filtrada pelo
Hibernate com o tenant do contexto):

```java
@Entity
@Table(name = "PEDIDO")
public class PedidoEntity extends TenantPersistenceEntityBase {
    // campos persistidos; o tenant é gravado e filtrado automaticamente
}
```

## Próximos passos

- [Criando Entidades](/docs/guias/creating-entities) - Padrões de entidade
- [Repositories](/docs/conceitos/repositories) - Repositórios e consultas
- [archbase-event-driven](/docs/modulos/event-driven) - Comandos e consultas
- [Regras de arquitetura](/docs/modulos/architecture-rules) - Verificação em teste
