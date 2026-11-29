---
title: archbase-starter
sidebar_position: 1
---

# archbase-starter

O **archbase-starter** é um agregador: não tem código próprio além de uma classe de configuração e junta os três
starters de base. É a combinação recomendada para aplicação com login e tenant.

```xml
<dependency>
    <groupId>br.com.archbase</groupId>
    <artifactId>archbase-starter</artifactId>
    <version>3.5.0</version>
</dependency>
```

```groovy
implementation 'br.com.archbase:archbase-starter:3.5.0'
```

Não há BOM do Archbase: use a mesma versão em todos os módulos `br.com.archbase` da aplicação.

## O que traz

| Starter | O que registra |
|---------|----------------|
| `archbase-starter-core` | Configuração MVC, `@EnableJpaAuditing`, varredura dos pacotes do framework, repositórios da aplicação por propriedade, RSQL (`ArchbaseRSQLJPASupport`), `Validator` com `ArchbaseMessageInterpolator`, executor de tarefas |
| `archbase-starter-security` | `archbase-security`: filtro JWT, cadeia de filtros padrão, segurança de método (`prePostEnabled`), endpoints de autenticação, criação das tabelas de segurança, cifragem (`ArchbaseCryptoService`) |
| `archbase-starter-multitenancy` | Interceptor que lê `X-TENANT-ID` e `X-COMPANY-ID`, `TaskDecorator` que propaga tenant e `SecurityContext` para `@Async` |

Módulos que chegam por esses starters: `archbase-domain-driven-design` (e com ele `archbase-query` e
`archbase-error-handling`), `archbase-domain-driven-design-spec`, `archbase-multitenancy`, `archbase-validation`,
`archbase-resource-logger` e `archbase-security`.

## O que não vem

| Módulo | Como usar |
|--------|-----------|
| `archbase-event-driven` (CQRS) | Declare a dependência e importe `MessageBusSpringConfiguration`; não há auto-configuração |
| `archbase-value-objects` | Declare a dependência |
| `archbase-security-oidc`, `archbase-controlplane` | Opcionais: dependência + propriedades de ativação |
| Hypersistence, Flyway, analytics, offline-sync | Starters próprios (`archbase-starter-hypersistence` etc.) |
| Servidor web e driver de banco | `spring-boot-starter-web` e o driver do seu banco |

## O que liga por padrão

| Recurso | Propriedade | Padrão |
|---------|-------------|--------|
| Configuração MVC, varredura dos pacotes do framework, auditoria JPA | `archbase.web.mvc.enabled` | `true` |
| Suporte RSQL | `archbase.rsql.enabled` | `true` |
| Tamanho máximo de página | `archbase.rsql.max-page-size` | `1000` (`<= 0` desliga) |
| Segurança (JWT, cadeia de filtros, segurança de método, esquema de segurança) | `archbase.security.enabled` | `true` |
| Interceptor de tenant e propagação de contexto para `@Async` | `archbase.multitenancy.enabled` | `true` |

`archbase.security.enabled=false` não registra nenhum componente do módulo de segurança, mas com o Spring Security
no classpath vale a cadeia padrão do Spring Boot, que exige autenticação em todas as rotas. A subida registra um WARN
dizendo isso.

## Configuração

### Obrigatória

Sem valor padrão; sem qualquer uma, a aplicação não sobe.

```yaml
archbase:
  security:
    jwt:
      secret-key: ${JWT_SECRET}        # Base64 padrão, >= 32 bytes decodificados (openssl rand -base64 48)
      token-expiration: 3600000        # ms
      refresh-expiration: 604800000    # ms
    whitelist: ""                      # rotas públicas separadas por vírgula; vazio é válido
    cors:
      allowed-origins: https://app.exemplo.com
      allowed-methods: GET,POST,PUT,PATCH,DELETE,OPTIONS
      allowed-headers: "*"
      allow-credentials: true
```

Uma aplicação com cadeia própria (`CustomSecurityConfiguration`) não usa a whitelist nem o CORS, mas as chaves de JWT
continuam obrigatórias.

### Recomendada

```yaml
spring:
  datasource:
    url: jdbc:postgresql://localhost:5432/meudb
    username: usuario
    password: senha

archbase:
  app:
    jpa:
      entities: com.minhaempresa.domain           # pacotes de entidades da aplicação
      repositories: com.minhaempresa.repository   # pacotes de repositórios da aplicação
      # component.scan: pacotes extras para component scan
    tenant:
      default:
        id: archbase
  security:
    scan-packages: com.minhaempresa               # sem isso nenhum @HasPermission é sincronizado
    crypto:
      key: ${ARCHBASE_CRYPTO_KEY}                 # Base64 de 16/24/32 bytes; vazia, ativar MFA falha
```

O starter declara as entidades e os repositórios de segurança, e com isso o Spring Boot deixaria de varrer o pacote da
aplicação; o starter acrescenta esse pacote (o da classe com `@SpringBootApplication`). `archbase.app.jpa.entities` /
`archbase.app.jpa.repositories` substituem o padrão pelos pacotes listados; `@EntityScan` /
`@EnableJpaRepositories` na aplicação também; `archbase.app.jpa.include-application-package=false` desliga o padrão.
Se um repositório desses pacotes já estiver registrado (pelo Boot ou pela aplicação), o starter não registra nada de
novo.

Os padrões de segurança preservam o comportamento de versões anteriores e deixam várias proteções desligadas. Antes
de ir para produção, veja a [configuração de segurança](/docs/configuracao/security-config).

## Uso

### Entidade e repositório

```java
@Entity
@Table(name = "PRODUTO")
@Getter
@Setter
public class Produto extends TenantPersistenceEntityBase {

    @Column(name = "NOME")
    private String nome;
}

public interface ProdutoRepository extends ArchbaseCommonJpaRepository<Produto, String, Long> {
}
```

`TenantPersistenceEntityBase` tem a coluna `TENANT_ID` com `@TenantId`: o Hibernate grava e filtra pelo tenant do
contexto. Sem multi-tenancy, use `PersistenceEntityBase`.

### Controller com permissão e RSQL

```java
@RestController
@RequestMapping("/api/produtos")
@ArchbaseResource(value = "PRODUTO", description = "Produtos")
public class ProdutoController {

    private final ProdutoRepository repository;

    public ProdutoController(ProdutoRepository repository) {
        this.repository = repository;
    }

    @GetMapping
    @HasPermission(action = "VIEW", description = "Consultar produtos")
    public Page<Produto> buscar(@RequestParam(required = false) String filter, Pageable pageable) {
        Specification<Produto> spec = filter == null
            ? Specification.unrestricted()
            : ArchbaseRSQLJPASupport.toSpecification(filter);
        return repository.findAll(spec, pageable);
    }
}
```

- `@HasPermission` só vale em **método** e exige `description`; `@ArchbaseResource` na classe evita repetir o
  recurso.
- Rotas públicas vão em `archbase.security.whitelist`. `@PermitAll`, `@RolesAllowed` e `@Secured` **não têm efeito**:
  só a segurança de método `prePost` está ligada.

### CQRS

O starter **não** registra `CommandBus`, `QueryBus` nem `EventBus`. Com `archbase-event-driven` declarado:

```java
@Configuration
@Import(MessageBusSpringConfiguration.class)
@HandlerScan(basePackages = "com.minhaempresa.handlers")
public class BarramentoConfig {
}
```

Detalhes em [CommandBus](/docs/api/command-bus) e [EventBus](/docs/api/event-bus).

## Starters alternativos

| Starter | Quando usar |
|---------|-------------|
| `archbase-starter-core` | Persistência, RSQL e validação sem a segurança do Archbase |
| `archbase-starter-security` | Raramente sozinho: traz o multitenancy, mas não o core; a aplicação declara os próprios repositórios com `@EnableJpaRepositories` |
| `archbase-starter-messaging` | Workers e serviços de mensageria, sem JPA de aplicação nem Spring Security |

## Testando a instalação

```java
@SpringBootTest
class ArchbaseStarterTest {

    @Autowired
    private ApplicationContext context;

    @Test
    void registraOsComponentesDoStarter() {
        assertFalse(context.getBeansOfType(ArchbaseRSQLJPASupport.class).isEmpty());
        assertFalse(context.getBeansOfType(ArchbaseJwtService.class).isEmpty());
    }
}
```

`ArchbaseJwtService` fica em `br.com.archbase.security.service`. O teste precisa de banco e das propriedades
obrigatórias.

## Solução de problemas

### A aplicação não sobe: placeholder não resolvido

Falta uma das propriedades obrigatórias (`archbase.security.jwt.*`, `archbase.security.whitelist`,
`archbase.security.cors.*`).

### Repositório da aplicação não é encontrado

O repositório está fora do pacote da classe com `@SpringBootApplication` e não foi listado em
`archbase.app.jpa.repositories` (nem em `@EnableJpaRepositories`), ou a aplicação desligou o padrão com
`archbase.app.jpa.include-application-package=false`.

### Nenhuma permissão aparece no cadastro

`archbase.security.scan-packages` não aponta para os pacotes com `@HasPermission`.

### Todas as rotas exigem login, inclusive as que deveriam ser públicas

Inclua-as em `archbase.security.whitelist`. As anotações `@PermitAll`, `@RolesAllowed` e `@Secured` são ignoradas.

## Próximos passos

- [archbase-security](/docs/modulos/security) - Segurança em detalhe
- [archbase-multitenancy](/docs/modulos/multitenancy) - Tenant e empresa
- [Quick Start](/docs/getting-started/quick-start) - Primeiro projeto completo
