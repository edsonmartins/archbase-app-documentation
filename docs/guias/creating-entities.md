---
title: Criando Entidades
sidebar_position: 2
---

# Criando entidades

Entidades representam conceitos do domínio que têm **identidade** e **ciclo de vida**. No Archbase, a entidade
persistida é uma entidade JPA que estende uma das bases de `br.com.archbase.ddd.domain.base` (módulo
`archbase-domain-driven-design-spec`, que chega pelo `archbase-starter-core`).

## Qual base usar

| Base | Quando |
|---|---|
| `TenantPersistenceEntityBase` | Dados de um tenant (o caso comum numa aplicação multi-tenant). Herda `TENANT_ID` com `@TenantId` |
| `PersistenceEntityBase` | Dados compartilhados por todos os tenants, ou aplicação sem multi-tenancy |
| `CompanyPersistenceEntityBase` | Dados de uma empresa dentro do tenant (`COMPANY_ID` + filtro `companyFilter`) |

As bases **não são genéricas** (`extends TenantPersistenceEntityBase`, sem `<Cliente, UUID>`). O id é `String`, com um
UUID gerado no construtor; `VERSAO` (`@Version`) começa em 1 e `DH_CRIACAO` recebe `now()` no construtor.
Veja a tabela de colunas em [archbase-domain-driven-design](/docs/modulos/domain-driven-design#bases-de-entidade-jpa).

## Entidade básica

```java
package com.exemplo.cadastro.dominio;

import br.com.archbase.ddd.domain.base.TenantPersistenceEntityBase;
import jakarta.persistence.Column;
import jakarta.persistence.Entity;
import jakarta.persistence.Table;
import jakarta.validation.constraints.Email;
import jakarta.validation.constraints.NotBlank;

@Entity
@Table(name = "CLIENTE")
public class Cliente extends TenantPersistenceEntityBase {

    @NotBlank
    @Column(name = "NOME", nullable = false)
    private String nome;

    @Email
    @Column(name = "EMAIL")
    private String email;

    @Column(name = "ATIVO")
    private boolean ativo = true;

    protected Cliente() {
        // JPA
    }

    public Cliente(String nome, String email) {
        this.nome = nome;
        this.email = email;
    }

    public void desativar() {
        this.ativo = false;
    }

    public String getNome() { return nome; }
    public String getEmail() { return email; }
    public boolean isAtivo() { return ativo; }
}
```

O construtor protegido sem argumentos é exigido pelo JPA e também gera um id novo — o Hibernate o sobrescreve com o
valor do banco ao carregar.

Para a entidade ser encontrada, o pacote precisa estar no *entity scan*. Com o `archbase-starter-core`, o pacote da
classe com `@SpringBootApplication` (e os subpacotes) já está; outro pacote vai em `archbase.app.jpa.entities` (ou em
`@EntityScan`).

### O que é preenchido sozinho

| Coluna | Preenchida por |
|---|---|
| `ID`, `VERSAO`, `DH_CRIACAO` | Construtor da base |
| `TENANT_ID` | Hibernate, ao inserir, com o tenant da sessão (`@TenantId`) |
| `USUARIO_CRIOU`, `ULTIMO_USUARIO_ALTEROU` | `AuditingEntityListener`, com o `@EnableJpaAuditing` e o `AuditorAware` do `archbase-starter-core` |
| `DH_ATUALIZACAO` | **Ninguém.** Preencha você, se precisar |
| `COMPANY_ID` (só em `CompanyPersistenceEntityBase`) | `CompanyEntityListener`, na criação, com a empresa do contexto; na atualização só se o registro ainda não tem empresa |

O tenant gravado é o da **sessão do Hibernate**, fixado quando ela abre. Pôr outro tenant no contexto no meio de um
método `@Transactional` não muda onde a entidade é gravada — veja
[Configuração multi-tenancy](/docs/guias/multitenancy-setup#quando-o-tenant-é-fixado).

## Validação

As bases JPA não declaram `validate()`. Há dois caminhos:

**Bean Validation** nos campos (como `@NotBlank` e `@Email` acima). Os serviços genéricos
(`CommonArchbaseService`, `SimpleArchbaseService`) conferem as restrições em `save` e lançam
`ConstraintViolationException` sem gravar; com o `archbase-error-handling`, a resposta HTTP é 400 com um erro por
campo. Fora desses serviços, quem valida é você (ou o `@Valid` do Spring MVC no corpo da requisição).

**Validador fluente** do `archbase-validation` (chega pelo `archbase-starter-core`), para regras que não cabem em
anotação:

```java
import br.com.archbase.validation.fluentvalidator.AbstractArchbaseValidator;
import br.com.archbase.validation.fluentvalidator.context.ArchbaseValidationResult;

import static br.com.archbase.validation.fluentvalidator.predicate.LogicalPredicate.not;
import static br.com.archbase.validation.fluentvalidator.predicate.StringPredicate.stringEmptyOrNull;

public class ClienteValidator extends AbstractArchbaseValidator<Cliente> {

    @Override
    public void rules() {
        ruleFor(Cliente::getNome)
                .must(not(stringEmptyOrNull()))
                .withMessage("Nome é obrigatório")
                .withFieldName("nome")
                .critical();
    }
}

ArchbaseValidationResult resultado = new ClienteValidator().validate(cliente);
if (!resultado.isValid()) {
    // resultado.getErrors(): ValidationError com campo, mensagem e código
}
```

`ArchbaseValidationResult` implementa o `br.com.archbase.ddd.domain.contracts.ValidationResult`, o mesmo tipo que
`DomainEntityBase.validate()` devolve no modelo de domínio sem JPA.

## Objetos de valor na entidade

O [archbase-value-objects](/docs/modulos/value-objects) traz `CPF`, `CNPJ`, `EmailAddress`, `Telefone` e `Endereco`
como `@Embeddable`:

```java
import br.com.archbase.valueobject.document.CPF;
import jakarta.persistence.Embedded;

@Entity
@Table(name = "CLIENTE")
public class Cliente extends TenantPersistenceEntityBase {

    @Embedded
    private CPF cpf;          // coluna "cpf"

    public void definirCpf(String valor) {
        this.cpf = CPF.of(valor);   // of(): confere os dígitos verificadores
    }
}
```

Para um objeto de valor próprio, escreva uma classe imutável com `equals`/`hashCode` por valor e anote-a com
`@Embeddable`; marque-a com `br.com.archbase.ddd.domain.contracts.ValueObject` se quiser o contrato do framework:

```java
import br.com.archbase.ddd.domain.contracts.ValueObject;
import jakarta.persistence.Column;
import jakarta.persistence.Embeddable;

import java.math.BigDecimal;
import java.math.RoundingMode;
import java.util.Objects;

@Embeddable
public class Dinheiro implements ValueObject {

    @Column(name = "VALOR", precision = 15, scale = 2)
    private BigDecimal valor;

    protected Dinheiro() {
        // JPA
    }

    private Dinheiro(BigDecimal valor) {
        this.valor = valor.setScale(2, RoundingMode.HALF_UP);
    }

    public static Dinheiro of(BigDecimal valor) {
        if (valor == null || valor.signum() < 0) {
            throw new IllegalArgumentException("Valor inválido");
        }
        return new Dinheiro(valor);
    }

    public Dinheiro somar(Dinheiro outro) {
        return new Dinheiro(valor.add(outro.valor));
    }

    public BigDecimal valor() { return valor; }

    @Override
    public boolean equals(Object o) {
        return o instanceof Dinheiro d && valor.compareTo(d.valor) == 0;
    }

    @Override
    public int hashCode() {
        return Objects.hash(valor.stripTrailingZeros());
    }
}
```

## Agregado com entidades filhas

Um agregado JPA é uma entidade raiz que controla as filhas e garante as invariantes:

```java
import br.com.archbase.ddd.domain.base.TenantPersistenceEntityBase;
import jakarta.persistence.*;

import java.util.ArrayList;
import java.util.Collections;
import java.util.List;

@Entity
@Table(name = "PEDIDO")
public class Pedido extends TenantPersistenceEntityBase {

    @Column(name = "CLIENTE_ID", nullable = false)
    private String clienteId;           // outro agregado: referência pelo id

    @Enumerated(EnumType.STRING)
    @Column(name = "STATUS", nullable = false)
    private StatusPedido status = StatusPedido.CRIADO;

    @OneToMany(mappedBy = "pedido", cascade = CascadeType.ALL, orphanRemoval = true)
    private List<ItemPedido> itens = new ArrayList<>();

    protected Pedido() {
    }

    public Pedido(String clienteId) {
        this.clienteId = clienteId;
    }

    public void adicionarItem(String produto, int quantidade) {
        if (status != StatusPedido.CRIADO) {
            throw new IllegalStateException("Só é possível alterar pedidos criados");
        }
        if (quantidade <= 0) {
            throw new IllegalArgumentException("Quantidade deve ser maior que zero");
        }
        itens.add(new ItemPedido(this, produto, quantidade));
    }

    public void confirmar() {
        if (itens.isEmpty()) {
            throw new IllegalStateException("Pedido sem itens");
        }
        this.status = StatusPedido.CONFIRMADO;
    }

    public List<ItemPedido> getItens() {
        return Collections.unmodifiableList(itens);
    }

    public StatusPedido getStatus() { return status; }
}

@Entity
@Table(name = "PEDIDO_ITEM")
class ItemPedido extends TenantPersistenceEntityBase {

    @ManyToOne(fetch = FetchType.LAZY)
    @JoinColumn(name = "PEDIDO_ID")
    private Pedido pedido;

    @Column(name = "PRODUTO")
    private String produto;

    @Column(name = "QUANTIDADE")
    private int quantidade;

    protected ItemPedido() {
    }

    ItemPedido(Pedido pedido, String produto, int quantidade) {
        this.pedido = pedido;
        this.produto = produto;
        this.quantidade = quantidade;
    }
}
```

Use `@Enumerated(EnumType.STRING)` em enums: sem ele o JPA grava o ordinal, e reordenar o enum muda o significado do
que já está gravado.

`AggregateRoot` (o contrato) não registra eventos: não existe `registerEvent`. Para avisar outras partes do sistema,
publique explicitamente pelo `EventPublisher` ou pelo `EventBus` do
[archbase-event-driven](/docs/modulos/event-driven) depois de gravar.

## Anotações de estereótipo

`@DomainEntity`, `@DomainAggregateRoot`, `@DomainValueObject` e afins (`br.com.archbase.ddd.domain.annotations`)
podem ser postas para documentar o papel da classe e para as regras de
[archbase-architecture-rules](/docs/modulos/architecture-rules). Não mudam comportamento em tempo de execução.

## Boas práticas

| Prática | Por quê |
|---|---|
| `TenantPersistenceEntityBase` por padrão | Sem `@TenantId`, a entidade não é isolada por tenant |
| Comportamento na entidade | Métodos como `confirmar()` mantêm as invariantes num lugar só |
| Referência a outro agregado pelo id | Evita carregar e alterar dois agregados na mesma transação |
| `@Enumerated(EnumType.STRING)` | O ordinal muda quando alguém reordena o enum |
| Não conte com `DH_ATUALIZACAO` | Ninguém a preenche automaticamente |

## Próximos passos

- [Criando Repositories](/docs/guias/creating-repositories)
- [archbase-domain-driven-design](/docs/modulos/domain-driven-design)
- [Value Objects](/docs/modulos/value-objects)
- [Configuração multi-tenancy](/docs/guias/multitenancy-setup)
