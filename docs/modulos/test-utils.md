---
title: archbase-test-utils
sidebar_position: 8
---

# archbase-test-utils

Utilitários para testes: um construtor de entidades por reflexão (`EntityBuilder`), um registro de fixtures
(`EntityFixture`), uma anotação de usuário autenticado simulado (`@WithMockArchbaseUser`) e uma anotação composta de
teste de integração (`@ArchbaseTest`). Não tem auto-configuração: são classes e anotações usadas direto nos testes.

## Instalação

```xml
<dependency>
    <groupId>br.com.archbase</groupId>
    <artifactId>archbase-test-utils</artifactId>
    <version>4.1.0</version>
    <scope>test</scope>
</dependency>
```

Não há BOM do Archbase: declare a versão explícita e use a mesma em todos os módulos Archbase.

Todas as dependências do módulo são de escopo `compile`, por isso o `<scope>test</scope>` acima:

| Dependência | Observação |
|---|---|
| `spring-boot-starter-test` | Sem `junit-vintage-engine` |
| `spring-security-test` | Base de `@WithMockArchbaseUser` |
| `archbase-domain-driven-design-spec` | |
| `lombok`, `jakarta.persistence-api` | |
| `archbase-multitenancy`, `archbase-security` | `optional`: não chegam ao projeto, e nenhuma classe do módulo as usa |

O módulo **não** traz banco de dados. Desde a 4.0.0 o H2 não chega mais à aplicação por nenhum módulo do Archbase
(antes vinha em escopo `compile` pelo `archbase-validation`). Se os testes usam H2, declare-o:

```xml
<dependency>
    <groupId>com.h2database</groupId>
    <artifactId>h2</artifactId>
    <scope>test</scope>
</dependency>
```

## @ArchbaseTest

Combina `@SpringBootTest` e `@ActiveProfiles("test")`, com os aliases `classes`, `properties`, `value` e `profiles`.
O perfil padrão é `test`; `value` e `profiles` são o mesmo atributo.

```java
import br.com.archbase.test.ArchbaseTest;

@ArchbaseTest(classes = MinhaAplicacao.class, properties = "archbase.security.schema.mode=off")
class ClienteRepositoryTest {

    @Autowired
    ClienteRepository clienteRepository;

    @Test
    void salva() { ... }
}

@ArchbaseTest(value = "integracao", classes = MinhaAplicacao.class)
class ClienteIntegracaoTest {
}
```

Não acrescenta `@Transactional`, `@AutoConfigureMockMvc` nem banco: use as anotações do Spring junto quando precisar.
As propriedades obrigatórias da aplicação (por exemplo `archbase.security.jwt.*`, se `archbase-security` estiver no
classpath) continuam obrigatórias no teste — ponha-as no `application-test.properties` ou em `properties`.

Até a 3.5.1 a anotação não podia ser usada: `value` e `profiles` tinham padrões diferentes (`{}` e `"test"`) e o
Spring recusava a anotação (`AnnotationConfigurationException: Misconfigured aliases`).

## EntityBuilder

Cria a instância pelo construtor sem argumentos e atribui campos por reflexão (procura o campo na classe e nas
superclasses, ignorando visibilidade). Campo inexistente lança `EntityBuilder.EntityBuilderException`.

```java
import br.com.archbase.test.builder.EntityBuilder;

Cliente cliente = EntityBuilder.of(Cliente.class)
        .set("nome", "Maria")
        .set("ativo", true)
        .with(c -> c.adicionarTelefone("11 99999-0000"))   // roda depois dos set(...)
        .build();

// Sem construtor sem argumentos: informe a fábrica
Cliente outro = EntityBuilder.of(Cliente.class)
        .set("nome", "João")
        .build(() -> new Cliente("COD-1"));
```

`EntityBuilder.withDefaults(Classe.class)` pré-preenche `id`, `code` (`"DEFAULT-<timestamp>"`), `version` (`0L`) e
`active` (`true`), cada um só quando o campo existe e é do tipo certo. O `id` é um UUID novo: como texto se o campo for
`String` (o caso de `PersistenceEntityBase`), como `java.util.UUID` se for desse tipo. Até a 3.5.1 o `id` era sempre
`UUID`, e `build()` falhava em toda entidade com id `String`.

```java
Produto produto = EntityBuilder.withDefaults(Produto.class)
        .set("nome", "Produto Teste")
        .build();
```

Como a atribuição é por reflexão, o builder não passa pelas regras do construtor ou dos métodos de negócio: serve
para montar estado de teste, não para validar invariantes.

## EntityFixture

Registro estático (um `HashMap` global, não sincronizado) de fábricas por nome. Não é bean do Spring.

```java
import br.com.archbase.test.fixture.EntityFixture;

EntityFixture.register("cliente-valido", () -> EntityBuilder.of(Cliente.class)
        .set("nome", "Cliente Teste")
        .build());

Cliente c = EntityFixture.create("cliente-valido");   // nova instância a cada chamada
```

Também há `unregister(nome)`, `clear()` e `isRegistered(nome)`. Nome não registrado lança
`IllegalArgumentException`. O registro sobrevive entre classes de teste da mesma JVM; chame `clear()` em
`@AfterEach`/`@AfterAll` se isso importar, e evite registrar fixtures em testes que rodam em paralelo.

## @WithMockArchbaseUser

Anotação de `spring-security-test` (`@WithSecurityContext`) para método ou classe. Monta um
`UsernamePasswordAuthenticationToken` com:

- principal `WithMockArchbaseUserFactory.ArchbaseTestPrincipal(username, tenantId, companyId, projectId)`;
- credencial `password`;
- uma autoridade por item de `roles`, com o prefixo `ROLE_` acrescentado quando falta.

| Atributo | Padrão |
|---|---|
| `username` | `test@example.com` |
| `password` | `password` |
| `roles` | `{"USER"}` |
| `tenantId` | `test-tenant` |
| `companyId` | `""` |
| `projectId` | `""` |

```java
import br.com.archbase.test.security.WithMockArchbaseUser;

@Test
@WithMockArchbaseUser(username = "admin@acme.com", roles = {"ADMIN"})
void listaClientes() {
    // SecurityContextHolder tem um usuário autenticado com ROLE_ADMIN
}
```

O principal implementa `java.security.Principal`, então `authentication.getName()` devolve o `username` (até a 3.5.1
devolvia o `toString()` do record).

:::warning O que a anotação não faz
- **Não preenche `ArchbaseTenantContext`**: `tenantId`, `companyId` e `projectId` ficam só dentro do principal. Defina
  o tenant à parte (ver abaixo).
- **O principal não é o `UserEntity` do `archbase-security`.** Tudo que exige esse tipo trata o usuário como ausente:
  `ArchbaseCurrentUser.of(...)` devolve vazio e a avaliação de `@HasPermission` **nega** o acesso. Serve para
  `@PreAuthorize("hasRole(...)")` e código que só olha as autoridades.
- Não há atributo de permissões (`permissions`, `userId`): as permissões do Archbase vêm do banco. Para testar
  `@HasPermission`, autentique um usuário real — ver [Guia de testes](/docs/guias/testing#testando-segurança).
:::

## Tenant nos testes

O módulo não tem utilitário de tenant. Use `ArchbaseTenantContext` (de `archbase-domain-driven-design-spec`)
diretamente e limpe no fim:

```java
import br.com.archbase.ddd.context.ArchbaseTenantContext;

@BeforeEach
void tenant() {
    ArchbaseTenantContext.setTenantId("tenant-teste");
}

@AfterEach
void limpar() {
    ArchbaseTenantContext.clear();
}
```

Com Hibernate, o tenant vale ao **abrir a sessão**: definir o tenant dentro de um método já `@Transactional` (ou com
open-in-view ligado) não troca o tenant da sessão aberta. Defina-o antes de entrar na transação. Em requisições via
`MockMvc`, o tenant vem do token ou do cabeçalho `X-TENANT-ID`.

## Próximos passos

- [Guias: Testes](/docs/guias/testing) — estratégias por camada
- [archbase-architecture-rules](/docs/modulos/architecture-rules) — regras de arquitetura em teste
