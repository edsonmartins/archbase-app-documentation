---
title: Instalação
sidebar_position: 1
---

# Instalação

Este guia mostra como adicionar o Archbase Framework a um projeto Spring Boot e quais propriedades ele exige.

## Requisitos

| Archbase | Spring Boot | Java | Build |
|----------|-------------|------|-------|
| 4.1.1 | 4.1.x (o framework é construído com 4.1.2) | 25 | Maven 3.6+ ou Gradle |
| 4.1.0 | 4.1.x (o framework é construído com 4.1.2) | 25 | Maven 3.6+ ou Gradle |
| 4.0.0 | 4.1.x (o framework é construído com 4.1.2) | 25 | Maven 3.6+ ou Gradle |

A linha 1.x fica na branch `V1` do repositório e não é coberta por esta documentação.

Não há BOM do Archbase: o pom raiz herda do `spring-boot-starter-parent` e cada artefato `br.com.archbase` é
declarado com a versão explícita. Use a **mesma versão** em todos os módulos Archbase da aplicação.

As versões publicadas, com as notas de cada uma, estão nas
[releases do GitHub](https://github.com/edsonmartins/archbase-app-framework/releases); para trocar de versão, veja o
[Guia de migração para a 4.0](/docs/getting-started/migracao-4.0).

## Escolha o starter

| Starter | O que traz | Quando usar |
|---------|------------|-------------|
| `archbase-starter-core` | Repositórios JPA (`ArchbaseCommonJpaRepository`), RSQL, validação, auditoria JPA, configuração MVC, resolvedor de tenant do Hibernate | Aplicação sem login do Archbase |
| `archbase-starter-security` | `archbase-security` (JWT, cadeia de filtros, `@HasPermission`, criação das tabelas de segurança) e `archbase-starter-multitenancy` | Raramente sozinho: sem o core, a aplicação declara os próprios repositórios com `@EnableJpaRepositories` |
| `archbase-starter-multitenancy` | Interceptor que lê `X-TENANT-ID`/`X-COMPANY-ID` e propagação do contexto para `@Async` | Já vem com os dois anteriores |
| `archbase-starter` | `starter-core` + `starter-security` + `starter-multitenancy` | Aplicação com login e tenant (recomendado) |

O `archbase-starter-security` **sempre** traz o multitenancy: as entidades de segurança usam `@TenantId` e não
gravam sem o resolvedor de tenant. Não existe combinação "segurança sem multi-tenancy"; numa aplicação de um tenant
só, o tenant é o de `archbase.app.tenant.default.id`.

Starters opcionais, fora do `archbase-starter`: `archbase-starter-hypersistence` (tipos JSON, array e range),
`archbase-starter-flyway`, `archbase-starter-messaging` (workers sem JPA de aplicação nem Spring Security),
`archbase-starter-analytics` e `archbase-starter-offline-sync`. Os módulos `archbase-security-oidc` (IdP externo) e
`archbase-controlplane` também são opcionais e só criam beans quando a aplicação os liga por propriedade.

## Maven

```xml title="pom.xml"
<properties>
    <java.version>25</java.version>
    <archbase.version>4.1.1</archbase.version>
</properties>

<dependencies>
    <dependency>
        <groupId>br.com.archbase</groupId>
        <artifactId>archbase-starter</artifactId>
        <version>${archbase.version}</version>
    </dependency>

    <!-- O Archbase não traz servidor web -->
    <dependency>
        <groupId>org.springframework.boot</groupId>
        <artifactId>spring-boot-starter-web</artifactId>
    </dependency>

    <!-- Nem driver de banco: declare o seu -->
    <dependency>
        <groupId>org.postgresql</groupId>
        <artifactId>postgresql</artifactId>
        <scope>runtime</scope>
    </dependency>
</dependencies>
```

:::caution H2 não vem mais junto
Até a 3.5.1 o `archbase-validation` trazia o H2 em escopo `compile`; sem `spring.datasource.url`, a aplicação subia
com um banco em memória em vez de falhar. Agora o driver é responsabilidade da aplicação. Quem usa H2 em teste
declara `com.h2database:h2` com `<scope>test</scope>`.
:::

## Gradle

```groovy title="build.gradle"
java {
    toolchain {
        languageVersion = JavaLanguageVersion.of(25)
    }
}

dependencies {
    implementation 'br.com.archbase:archbase-starter:4.1.1'
    implementation 'org.springframework.boot:spring-boot-starter-web'
    runtimeOnly 'org.postgresql:postgresql'
}
```

## Configuração obrigatória

Com o `archbase-starter` (ou o `archbase-starter-security`), estas propriedades **não têm valor padrão**: sem
qualquer uma delas o placeholder não resolve e a aplicação não sobe.

```yaml title="src/main/resources/application.yml"
archbase:
  security:
    jwt:
      secret-key: ${JWT_SECRET}         # Base64 padrão (não URL-safe), >= 32 bytes decodificados
      token-expiration: 3600000         # ms (1 hora)
      refresh-expiration: 604800000     # ms (7 dias)
    whitelist: /api/v1/public/**        # rotas públicas separadas por vírgula; "" é válido
    cors:
      allowed-origins: https://app.minhaempresa.com
      allowed-methods: GET,POST,PUT,PATCH,DELETE,OPTIONS
      allowed-headers: "*"
      allow-credentials: true
```

Gere a chave com `openssl rand -base64 48`.

Sem obrigatoriedade, mas sem efeito se vazias:

| Propriedade | O que acontece se ficar vazia |
|-------------|-------------------------------|
| `archbase.security.scan-packages` | Nenhum `@HasPermission` é sincronizado com o cadastro de ações |
| `archbase.security.crypto.key` | Ativar MFA falha (a chave AES cifra o segredo em repouso) |
| `archbase.app.tenant.default.id` | Operação sem tenant no contexto usa `archbase` e registra WARN |

## Banco e pacotes da aplicação

```yaml title="src/main/resources/application.yml"
spring:
  application:
    name: minha-aplicacao
  datasource:
    url: jdbc:postgresql://localhost:5432/meudb
    username: usuario
    password: senha
  jpa:
    hibernate:
      ddl-auto: update   # para desenvolvimento; em produção, use migração (Flyway)

archbase:
  app:
    jpa:
      entities: com.minhaempresa.minhaapp.domain
      repositories: com.minhaempresa.minhaapp.repository
    tenant:
      default:
        id: archbase
  security:
    scan-packages: com.minhaempresa.minhaapp
```

Entidades e repositórios no pacote da classe com `@SpringBootApplication` (e nos subpacotes) são registrados sozinhos,
com a implementação `CommonArchbaseJpaRepository`, que é a que sustenta os métodos extras de
`ArchbaseCommonJpaRepository`. Para pacotes fora dele, informe-os em `archbase.app.jpa.entities` e
`archbase.app.jpa.repositories` (com a propriedade, só os pacotes listados valem). Até a 3.5.1 era preciso informar
sempre: o `@EntityScan` do starter fazia o Spring Boot parar de varrer o pacote da aplicação. Quem prefere anotação
declara o equivalente, e aí o pacote padrão não é acrescentado:

```java
@SpringBootApplication
@EntityScan("com.minhaempresa.minhaapp.domain")
@EnableJpaRepositories(basePackages = "com.minhaempresa.minhaapp.repository",
                       repositoryBaseClass = CommonArchbaseJpaRepository.class)
public class MinhaAplicacao { }
```

As tabelas de segurança são criadas na subida pelo `archbase.security.schema.mode=apply` (padrão): a rotina compara
as entidades de segurança com o banco e cria só o que falta, sem nunca remover ou alterar o que existe.

## Módulos individuais

Os starters são a forma recomendada. Módulos avulsos também podem ser declarados, sempre com a mesma versão:

```xml
<!-- CQRS em memória: não tem auto-configuração, a aplicação importa MessageBusSpringConfiguration -->
<dependency>
    <groupId>br.com.archbase</groupId>
    <artifactId>archbase-event-driven</artifactId>
    <version>4.1.1</version>
</dependency>

<!-- Objetos de valor brasileiros (nenhum starter traz) -->
<dependency>
    <groupId>br.com.archbase</groupId>
    <artifactId>archbase-value-objects</artifactId>
    <version>4.1.1</version>
</dependency>

<!-- Regras de arquitetura para testes -->
<dependency>
    <groupId>br.com.archbase</groupId>
    <artifactId>archbase-architecture-rules</artifactId>
    <version>4.1.1</version>
    <scope>test</scope>
</dependency>
```

## Verificando a instalação

```java title="src/test/java/com/minhaempresa/minhaapp/ArchbaseInstalacaoTest.java"
import br.com.archbase.query.rsql.jpa.ArchbaseRSQLJPASupport;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.context.ApplicationContext;

import static org.junit.jupiter.api.Assertions.assertFalse;

@SpringBootTest
class ArchbaseInstalacaoTest {

    @Autowired
    private ApplicationContext context;

    @Test
    void sobeComOArchbase() {
        // registrado pelo archbase-starter-core com archbase.rsql.enabled=true (padrão)
        assertFalse(context.getBeansOfType(ArchbaseRSQLJPASupport.class).isEmpty());
    }
}
```

O teste precisa de um banco: aponte `spring.datasource.*` para um banco de teste (Testcontainers, ou H2 declarado
em escopo `test`).

## Solução de problemas

:::danger `Could not resolve placeholder 'archbase.security.jwt.secret-key'`
Falta uma das propriedades obrigatórias de JWT, whitelist ou CORS. Todas estão listadas em
[Configuração obrigatória](#configuração-obrigatória).
:::

:::danger `Not a managed type` ou repositório da aplicação não encontrado
A entidade ou o repositório está fora do pacote da classe com `@SpringBootApplication` e não foi listado em
`archbase.app.jpa.entities` / `archbase.app.jpa.repositories` (ou em `@EntityScan` / `@EnableJpaRepositories`). Com a
propriedade ou a anotação, só os pacotes informados valem.
:::

:::danger `Failed to determine a suitable driver class`
Não há driver nem `spring.datasource.url`. Desde a 4.0.0 o H2 não vem mais junto.
:::

## Próximos passos

- [Quick Start](/docs/getting-started/quick-start) - Crie seu primeiro projeto
- [Estrutura do Projeto](/docs/getting-started/project-structure) - Organização recomendada
- [archbase-starter](/docs/modulos/starter) - O que cada starter liga
