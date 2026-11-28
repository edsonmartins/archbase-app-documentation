---
title: DomainEntityBase
sidebar_position: 1
---

# DomainEntityBase e as bases de entidade

O Archbase tem duas famílias de classes base, em `br.com.archbase.ddd.domain.base`
(`archbase-domain-driven-design-spec`):

- **Modelo de domínio, sem JPA**: `DomainEntityBase<T>` e `DomainAggregatorBase<T>`. Têm id `ArchbaseIdentifier`,
  campos de auditoria e o método abstrato `validate()`.
- **Entidades JPA**: `PersistenceEntityBase`, `TenantPersistenceEntityBase` e `CompanyPersistenceEntityBase`.
  São `@MappedSuperclass`, **não genéricas**, com id `String`, e **não** declaram `validate()`.

![Hierarquia das bases de entidade](/img/entity-base-hierarchy.svg)

## DomainEntityBase

```java
public abstract class DomainEntityBase<T extends AggregateRoot<T, Identifier>> implements Entity<T, Identifier>
```

`T` é o **agregado ao qual a entidade pertence**, não a própria entidade. Ele precisa ser
`AggregateRoot<T, Identifier>` com o tipo do id exatamente `Identifier` (na prática, uma classe que estende
`DomainAggregatorBase<T>`).

| Membro | Descrição |
|--------|-----------|
| `getId()` | `ArchbaseIdentifier` (UUID em `String`, gerado no construtor sem argumentos) |
| `getCode()` | Código de negócio |
| `getVersion()` | Versão; começa em `1` |
| `getCreateEntityDate()` / `getUpdateEntityDate()` | Datas de criação e atualização |
| `getCreatedByUser()` / `getLastModifiedByUser()` | Usuários de criação e de alteração |
| `createdBy(SecurityUser)` / `modifiedBy(SecurityUser)` | Preenchem usuário e datas de auditoria |
| `abstract ValidationResult validate()` | Validação da entidade (`br.com.archbase.ddd.domain.contracts.ValidationResult`) |
| `equals` / `hashCode` | Pelo id |

Construtores: `()`, `(String code)`, `(String id, String code)` e
`(id, code, version, updateEntityDate, createEntityDate, createdByUser, lastModifiedByUser)` (este último para
reconstruir a partir da persistência).

`DomainAggregatorBase<T>` tem os mesmos campos e construtores, implementa `AggregateRoot<T, Identifier>`, tem
setters e **não** sobrescreve `equals`/`hashCode`.

Não há setter de id nem campos ou getters `getCreatedAt`/`getUpdatedAt`; os nomes são os da tabela acima.

## Criando entidades de domínio

```java
package com.exemplo.domain.model;

import br.com.archbase.ddd.domain.annotations.DomainAggregateRoot;
import br.com.archbase.ddd.domain.base.DomainAggregatorBase;
import br.com.archbase.validation.fluentvalidator.AbstractArchbaseValidator;
import br.com.archbase.validation.fluentvalidator.context.ArchbaseValidationResult;

import static br.com.archbase.validation.fluentvalidator.predicate.LogicalPredicate.not;
import static br.com.archbase.validation.fluentvalidator.predicate.StringPredicate.stringEmptyOrNull;

@DomainAggregateRoot
public class Cliente extends DomainAggregatorBase<Cliente> {

    private String nome;
    private String email;

    public Cliente(String nome, String email) {
        this.nome = nome;
        this.email = email;
    }

    public String getNome() { return nome; }
    public String getEmail() { return email; }

    @Override
    public ArchbaseValidationResult validate() {
        return new Validator().validate(this);
    }

    static class Validator extends AbstractArchbaseValidator<Cliente> {
        @Override
        public void rules() {
            ruleFor(Cliente::getNome)
                .must(not(stringEmptyOrNull()))
                .withMessage("Nome é obrigatório")
                .withFieldName("nome");
        }
    }
}
```

`ArchbaseValidationResult` implementa o `ValidationResult` dos contratos, então pode ser o tipo de retorno de
`validate()`. Uma entidade interna do agregado:

```java
import br.com.archbase.ddd.domain.base.DomainEntityBase;

public class ContatoCliente extends DomainEntityBase<Cliente> {

    private final String telefone;

    public ContatoCliente(String telefone) {
        this.telefone = telefone;
    }

    public String getTelefone() { return telefone; }

    @Override
    public ArchbaseValidationResult validate() {
        return ArchbaseValidationResult.ok();
    }
}
```

O `archbase-security` usa esse padrão: `Resource extends DomainAggregatorBase<Resource>`,
`UserGroup extends DomainEntityBase<User>`.

## As bases JPA

```java
@Entity
@Table(name = "CLIENTE")
public class ClienteEntity extends TenantPersistenceEntityBase {
    @Column(name = "NOME")
    private String nome;
}
```

| Classe | Colunas | Isolamento |
|--------|---------|------------|
| `PersistenceEntityBase` | `ID`, `CODIGO`, `VERSAO` (`@Version`), `DH_CRIACAO`, `USUARIO_CRIOU`, `DH_ATUALIZACAO`, `ULTIMO_USUARIO_ALTEROU` | nenhum |
| `TenantPersistenceEntityBase` (estende a anterior) | as mesmas + `TENANT_ID` (`@TenantId`) | por tenant |
| `CompanyPersistenceEntityBase` (**não** estende as anteriores) | `ID`, `CODE`, `VERSION`, `CREATION_DATE`, `CREATED_BY`, `UPDATE_DATE`, `LAST_MODIFIED_BY`, `TENANT_ID`, `COMPANY_ID` | por tenant e empresa |

O que é preenchido automaticamente:

- O construtor sem argumentos gera o id (UUID), `version = 1` e `createEntityDate = now()`.
- `USUARIO_CRIOU` (`@CreatedBy`) e `ULTIMO_USUARIO_ALTEROU` (`@LastModifiedBy`) só com `@EnableJpaAuditing` e um
  `AuditorAware`; o `archbase-starter-core` liga os dois.
- `DH_ATUALIZACAO` **nunca** é preenchida automaticamente.
- `CompanyPersistenceEntityBase` não tem o `AuditingEntityListener`: usuários de criação e alteração não são
  preenchidos.

Para validar uma entidade JPA, use um validador fluente separado (`new ClienteValidator().validate(entidade)`) ou
Bean Validation (`@NotBlank` etc.), conferida pelos serviços genéricos do `archbase-domain-driven-design`.

## Callbacks de ciclo de vida

As bases JPA não usam `@PrePersist`/`@PreUpdate`, então a entidade pode declarar os seus:

```java
@Entity
@Table(name = "PEDIDO")
public class Pedido extends TenantPersistenceEntityBase {

    @PreUpdate
    protected void aoAtualizar() {
        setUpdateEntityDate(LocalDateTime.now());   // DH_ATUALIZACAO não é preenchida pelo framework
    }

    @PostLoad
    protected void aoCarregar() {
        // executado depois de carregar do banco
    }
}
```

## equals e hashCode

As bases JPA **não** sobrescrevem `equals`/`hashCode`: valem os de `Object` (identidade da instância). Como o id é
gerado no construtor, já existe antes de gravar, e comparar pelo id é seguro:

```java
@Entity
@Table(name = "CLIENTE")
public class ClienteEntity extends TenantPersistenceEntityBase {

    @Override
    public boolean equals(Object o) {
        if (this == o) return true;
        if (!(o instanceof ClienteEntity outro)) return false;
        return getId() != null && getId().equals(outro.getId());
    }

    @Override
    public int hashCode() {
        return getClass().hashCode();
    }
}
```

`DomainEntityBase` já compara pelo id; `DomainAggregatorBase` não.

## Próximos passos

- [Agregados](/docs/conceitos/aggregates) - `AggregateRoot` e consistência
- [Repositories](/docs/conceitos/repositories) - Persistência
