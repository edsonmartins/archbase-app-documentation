---
title: Introdução
sidebar_position: 1
---

# Bem-vindo ao Archbase Framework

Archbase é um framework Java para aplicações corporativas, construído sobre **Spring Boot 4.1** e **Java 25**
(versão atual: **4.1.0**; notas de cada versão nas [releases do GitHub](https://github.com/edsonmartins/archbase-app-framework/releases)). Serve tanto para aplicações simples, com entidades JPA e CRUD, quanto para aplicações
modeladas com **DDD (Domain-Driven Design)**, com agregados, objetos de valor, portas e adaptadores.

## Características principais

:::info Destaques
- **DDD**: bases de entidade JPA, contratos de agregado, objeto de valor, repositório e especificação
- **Multi-tenancy**: isolamento por coluna (`TENANT_ID` com `@TenantId` do Hibernate)
- **Segurança**: JWT, autorização por `@HasPermission` (avaliada em cinco portões), MFA, token de API, trilha de auditoria
- **CQRS**: barramentos de comando, consulta e evento **em memória e síncronos**
- **Consultas dinâmicas**: filtros RSQL convertidos em `Specification` do JPA
- **Auto-configuração**: starters do Spring Boot; módulos opcionais só carregam se a aplicação adicionar a
  dependência **e** ligar a propriedade correspondente
:::

## Arquitetura

O framework favorece a **arquitetura hexagonal** (portas e adaptadores): o domínio no centro, casos de uso e portas
em volta, adaptadores (REST, JPA) na borda. O próprio módulo `archbase-security` é organizado assim.

![Arquitetura hexagonal no Archbase](/img/hexagonal-architecture.svg)

| Camada | O que fica nela | Tipos do Archbase |
|--------|-----------------|-------------------|
| **Domínio** | Agregados, entidades, objetos de valor, regras | `DomainAggregatorBase`, `DomainEntityBase`, `AggregateRoot`, `ValueObject`, `ArchbaseSpecification` |
| **Aplicação e portas** | Casos de uso, comandos, consultas, interfaces de saída | `CommandBus`, `QueryBus`, `EntityPersistencePort`, `FindDataWithFilterQuery` |
| **Adaptadores** | Controllers REST, persistência JPA | `@HasPermission`, `PersistenceEntityBase`, `ArchbaseCommonJpaRepository` |

As camadas podem ser declaradas com as anotações de `archbase-architecture` e verificadas em teste com
`archbase-architecture-rules`. Sem as regras, as anotações são só documentação.

## Módulos principais

| Módulo | Descrição |
|--------|-----------|
| `archbase-starter` | Agrega `archbase-starter-core`, `archbase-starter-security` e `archbase-starter-multitenancy` |
| `archbase-starter-core` | Repositórios JPA, RSQL, validação, auditoria JPA, configuração MVC |
| `archbase-domain-driven-design-spec` | Contratos DDD, bases de entidade, `ArchbaseTenantContext` |
| `archbase-domain-driven-design` | Implementação JPA dos repositórios (`ArchbaseCommonJpaRepository`) |
| `archbase-event-driven` | `CommandBus`, `QueryBus` e `SimpleEventBus` em memória (sem auto-configuração) |
| `archbase-security` | Autenticação JWT, `@HasPermission`, MFA, token de API |
| `archbase-multitenancy` | Interceptor de tenant, resolvedor do Hibernate, propagação para `@Async` |
| `archbase-query` | RSQL para JPA |
| `archbase-validation` | Validação fluente (`AbstractArchbaseValidator`) |
| `archbase-value-objects` | `CPF`, `CNPJ`, `EmailAddress`, `Telefone`, `Endereco` como `@Embeddable` |
| `archbase-test-utils` | Fixtures, builders e utilitários de segurança para testes |

O framework tem 40 módulos. Os opcionais (IdP externo, Control Plane, analytics, offline-sync, Hypersistence,
Flyway, monólito modular, CQRS) ficam fora do `archbase-starter` e entram só se a aplicação declarar a dependência.

## Começando rápido

### 1. Adicione as dependências

O Archbase não traz driver de banco nem servidor web: declare os dois.

```xml
<dependency>
    <groupId>br.com.archbase</groupId>
    <artifactId>archbase-starter</artifactId>
    <version>4.1.0</version>
</dependency>
<dependency>
    <groupId>org.springframework.boot</groupId>
    <artifactId>spring-boot-starter-web</artifactId>
</dependency>
<dependency>
    <groupId>org.postgresql</groupId>
    <artifactId>postgresql</artifactId>
    <scope>runtime</scope>
</dependency>
```

### 2. Crie uma entidade

As bases de entidade não são genéricas: o id é `String` (UUID gerado no construtor) e as colunas de auditoria
(`DH_CRIACAO`, `USUARIO_CRIOU`, `VERSAO`...) são herdadas.

```java
import br.com.archbase.ddd.domain.base.TenantPersistenceEntityBase;
import jakarta.persistence.Column;
import jakarta.persistence.Entity;
import jakarta.persistence.Table;
import lombok.Getter;
import lombok.Setter;

@Entity
@Table(name = "CLIENTE")
@Getter
@Setter
public class Cliente extends TenantPersistenceEntityBase {

    @Column(name = "NOME")
    private String nome;

    @Column(name = "EMAIL")
    private String email;
}
```

Sem multi-tenancy, estenda `PersistenceEntityBase`.

### 3. Crie um repositório

```java
import br.com.archbase.ddd.infraestructure.persistence.jpa.repository.ArchbaseCommonJpaRepository;

public interface ClienteRepository extends ArchbaseCommonJpaRepository<Cliente, String, Long> {
    // CRUD, QueryDSL, JpaSpecificationExecutor (RSQL) e revisões (Envers)
}
```

### 4. Configure a aplicação

As propriedades de JWT, whitelist e CORS **não têm valor padrão**: sem elas a aplicação não sobe.

```yaml
spring:
  datasource:
    url: jdbc:postgresql://localhost:5432/meudb
    username: usuario
    password: senha

archbase:
  app:
    jpa:
      entities: com.minhaempresa.domain          # pacotes das suas entidades
      repositories: com.minhaempresa.repository  # pacotes dos seus repositórios
    tenant:
      default:
        id: archbase
  security:
    scan-packages: com.minhaempresa              # onde estão os @HasPermission
    jwt:
      secret-key: ${JWT_SECRET}                  # Base64 de >= 32 bytes (openssl rand -base64 48)
      token-expiration: 3600000                  # ms
      refresh-expiration: 604800000              # ms
    whitelist: /api/v1/public/**                 # "" = nenhuma rota pública
    cors:
      allowed-origins: https://app.minhaempresa.com
      allowed-methods: GET,POST,PUT,PATCH,DELETE,OPTIONS
      allowed-headers: "*"
      allow-credentials: true
```

Entidades e repositórios no pacote da classe com `@SpringBootApplication` (e nos subpacotes) são encontrados sozinhos;
`archbase.app.jpa.entities` e `archbase.app.jpa.repositories` só são precisas para pacotes fora dele. O passo a passo
completo está no [Quick Start](/docs/getting-started/quick-start).

:::warning Antes de produção
Os padrões de segurança preservam o comportamento de versões anteriores e deixam várias proteções desligadas
(política dos endpoints administrativos, `token_use` estrito, token na query string etc.). Revise a
[configuração de segurança](/docs/configuracao/security-config) antes de publicar.
:::

## Próximos passos

- [Instalação](/docs/getting-started/installation) - Starters, requisitos e propriedades
- [Quick Start](/docs/getting-started/quick-start) - Seu primeiro projeto
- [Conceitos DDD](/docs/conceitos/ddd) - Fundamentos
- [archbase-starter](/docs/modulos/starter) - O que o starter liga

## Quando usar Archbase?

:::tip Use Archbase para
- Aplicações corporativas com regras de negócio complexas
- Sistemas que precisam de multi-tenancy
- Projetos que precisam de autorização granular e trilha de auditoria
- Equipes que praticam DDD
:::

:::caution Considere alternativas para
- APIs CRUD simples sem regras de negócio
- Protótipos descartáveis
- Microsserviços que não precisam de segurança nem de tenant
:::
