---
title: Testes
sidebar_position: 8
---

# Testes

Como testar uma aplicação Archbase em cada camada: domínio sem Spring, serviços com mocks, integração com o contexto
real, segurança com login de verdade e arquitetura com regras ArchUnit. O ferramental vem de
[archbase-test-utils](/docs/modulos/test-utils) e [archbase-architecture-rules](/docs/modulos/architecture-rules),
sobre JUnit Jupiter (versão do BOM do Spring Boot 4.1.2), AssertJ e Mockito.

![Camadas de teste e a ferramenta de cada uma](/img/testing-layers.svg)

## Dependências

```xml
<dependency>
    <groupId>br.com.archbase</groupId>
    <artifactId>archbase-test-utils</artifactId>
    <version>4.1.0</version>
    <scope>test</scope>
</dependency>
<dependency>
    <groupId>br.com.archbase</groupId>
    <artifactId>archbase-architecture-rules</artifactId>
    <version>4.1.0</version>
    <scope>test</scope>
</dependency>

<!-- Banco dos testes: o Archbase não traz H2 desde a 4.0.0 -->
<dependency>
    <groupId>com.h2database</groupId>
    <artifactId>h2</artifactId>
    <scope>test</scope>
</dependency>

<!-- MockMvc com @AutoConfigureMockMvc: no Spring Boot 4 fica num módulo próprio -->
<dependency>
    <groupId>org.springframework.boot</groupId>
    <artifactId>spring-boot-webmvc-test</artifactId>
    <scope>test</scope>
</dependency>
```

O H2 é só para teste. Até a 3.5.1 ele chegava a toda aplicação em escopo `compile` (pelo `archbase-validation`), e sem
URL de banco configurada o Spring Boot subia com um H2 em memória em vez de falhar. Agora a aplicação declara o driver
do banco real e, se os testes usam H2, o H2 em escopo `test`.

## Testes de domínio

Entidades de domínio estendem `DomainEntityBase<T>` e implementam `validate()`, que devolve um `ValidationResult`
(`isValid()`, `getErrors()` com `ValidationError` — `getField()`, `getMessage()`, `getCode()`). As bases JPA
(`PersistenceEntityBase`, `TenantPersistenceEntityBase`) não declaram `validate()`.

```java
import br.com.archbase.ddd.domain.contracts.ValidationError;
import br.com.archbase.ddd.domain.contracts.ValidationResult;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;

class ClienteTest {

    @Test
    @DisplayName("cliente sem nome é inválido")
    void clienteSemNome() {
        Cliente cliente = new Cliente("", "email@example.com");

        ValidationResult result = cliente.validate();

        assertThat(result.isValid()).isFalse();
        assertThat(result.getErrors())
            .extracting(ValidationError::getField)
            .contains("nome");
    }

    @Test
    @DisplayName("não desativa cliente com pedidos em aberto")
    void naoDesativaComPedidosEmAberto() {
        Cliente cliente = new Cliente("João", "joao@example.com");
        cliente.registrarPedidoEmAberto();

        assertThatThrownBy(cliente::desativar)
            .isInstanceOf(IllegalStateException.class);
    }
}
```

`Cliente`, `registrarPedidoEmAberto()` e `desativar()` são da aplicação. Para montar estado sem passar pelo construtor,
use `EntityBuilder` (atribui campos por reflexão) ou registre fábricas com `EntityFixture`:

```java
import br.com.archbase.test.builder.EntityBuilder;

Produto produto = EntityBuilder.withDefaults(Produto.class)   // id, code, version, active quando existirem
        .set("nome", "Produto Teste")
        .set("preco", new BigDecimal("10.00"))
        .build();
```

Value objects se testam do mesmo jeito: construção válida, recusa de valor inválido e igualdade por valor
(`equals`/`hashCode`).

## Testes de serviço (Mockito)

```java
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.InjectMocks;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;

import static org.mockito.ArgumentMatchers.any;
import static org.mockito.Mockito.*;

@ExtendWith(MockitoExtension.class)
class PedidoServiceTest {

    @Mock
    PedidoRepository pedidoRepository;

    @Mock
    ClienteRepository clienteRepository;

    @InjectMocks
    PedidoService pedidoService;

    @Test
    void criaPedidoQuandoClienteExiste() {
        when(clienteRepository.findById("c-1")).thenReturn(Optional.of(new Cliente("João", "joao@teste.com")));
        when(pedidoRepository.save(any())).thenAnswer(inv -> inv.getArgument(0));

        pedidoService.criar(new CriarPedido("c-1", List.of()));

        verify(pedidoRepository).save(any(Pedido.class));
    }
}
```

Teste com mock não exercita JPA, tenant, filtros de segurança nem `@Transactional`; os defeitos que só aparecem em
tempo de execução precisam do teste de integração.

## Testes de integração

`@ArchbaseTest` é `@SpringBootTest` + `@ActiveProfiles("test")`. Ele não traz banco nem configuração: o contexto sobe
com as mesmas exigências da aplicação. Com `archbase-security` no classpath, as propriedades sem padrão
(`archbase.security.jwt.*`, `whitelist`, `cors.*`) são obrigatórias também no teste — sem elas o contexto não sobe.

```properties title="src/test/resources/application-test.properties"
spring.datasource.url=jdbc:h2:mem:app-test;DB_CLOSE_DELAY=-1
spring.jpa.hibernate.ddl-auto=create-drop

archbase.security.jwt.secret-key=MDEyMzQ1Njc4OWFiY2RlZjAxMjM0NTY3ODlhYmNkZWY=
archbase.security.jwt.token-expiration=3600000
archbase.security.jwt.refresh-expiration=86400000
archbase.security.whitelist=
archbase.security.cors.allowed-origins=*
archbase.security.cors.allowed-methods=*
archbase.security.cors.allowed-headers=*
archbase.security.cors.allow-credentials=false
archbase.app.tenant.default.id=tenant-teste
```

A chave do exemplo é só de teste (Base64 de 32 bytes). Em produção gere com `openssl rand -base64 48`.

```java
import br.com.archbase.query.rsql.jpa.ArchbaseRSQLJPASupport;
import br.com.archbase.test.ArchbaseTest;
import org.springframework.data.jpa.domain.Specification;

@ArchbaseTest(classes = MinhaAplicacao.class)
class PedidoRepositoryIT {

    @Autowired
    PedidoRepository pedidoRepository;

    @Test
    void filtraPorClienteComRsql() {
        pedidoRepository.save(new Pedido("c-1"));
        pedidoRepository.save(new Pedido("c-1"));
        pedidoRepository.save(new Pedido("c-2"));

        Specification<Pedido> spec = ArchbaseRSQLJPASupport.toSpecification("clienteId==c-1");

        assertThat(pedidoRepository.findAll(spec)).hasSize(2);
    }
}
```

O filtro vai por RSQL em vez de `findByClienteId`: as regras DDD de `archbase-architecture-rules` recusam métodos
derivados e `@Query` no repositório.

`@DataJpaTest` não vem com `spring-boot-starter-test` no Spring Boot 4 (fica num módulo de teste separado) e não é o
caminho usado nos testes do próprio framework, que sobem o contexto com `@SpringBootTest` e H2.

### Testcontainers

Para o banco real, troque a URL por um container (dependências `org.testcontainers` declaradas pela aplicação):

```java
@Testcontainers
@ArchbaseTest(classes = MinhaAplicacao.class)
class PostgresIT {

    @Container
    static PostgreSQLContainer<?> postgres = new PostgreSQLContainer<>("postgres:16");

    @DynamicPropertySource
    static void datasource(DynamicPropertyRegistry registry) {
        registry.add("spring.datasource.url", postgres::getJdbcUrl);
        registry.add("spring.datasource.username", postgres::getUsername);
        registry.add("spring.datasource.password", postgres::getPassword);
    }
}
```

## Testando segurança

Todos os endpoints exigem autenticação por padrão (`anyRequest().authenticated()`), e `@HasPermission` é avaliado
contra o usuário e as permissões gravados no banco. Há dois caminhos, que testam coisas diferentes:

| Caminho | Serve para | Não serve para |
|---|---|---|
| `@WithMockArchbaseUser(roles = ...)` | Código que só olha autoridades: `@PreAuthorize("hasRole(...)")` | `@HasPermission`: o principal não é `UserEntity`, e a avaliação **nega** |
| Login real em `/api/v1/auth/authenticate` | `@HasPermission`, tenant do token, refresh, logout | — |

`@WithMockUser` do Spring tem a mesma limitação de `@WithMockArchbaseUser`.

```java
import br.com.archbase.security.persistence.UserEntity;
import br.com.archbase.security.repository.UserJpaRepository;
import br.com.archbase.test.ArchbaseTest;
import org.springframework.boot.webmvc.test.autoconfigure.AutoConfigureMockMvc;
import org.springframework.http.MediaType;
import org.springframework.security.crypto.password.PasswordEncoder;
import org.springframework.test.web.servlet.MockMvc;
import tools.jackson.databind.ObjectMapper;

import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

@ArchbaseTest(classes = MinhaAplicacao.class)
@AutoConfigureMockMvc
class PedidoSegurancaIT {

    @Autowired MockMvc mockMvc;
    @Autowired UserJpaRepository userRepository;
    @Autowired PasswordEncoder passwordEncoder;

    final ObjectMapper json = new ObjectMapper();

    @BeforeEach
    void usuario() {
        UserEntity user = UserEntity.builder()
                .id(UUID.randomUUID().toString())
                .createEntityDate(LocalDateTime.now())
                .name("Usuário de Teste")
                .description("Usuário de Teste")
                .email("usuario@acme.com")
                .userName("usuario@acme.com")
                .password(passwordEncoder.encode("senha-de-teste"))
                .isAdministrator(false)
                .accountDeactivated(false)
                .accountLocked(false)
                .changePasswordOnNextLogin(false)
                .passwordNeverExpires(true)
                .allowPasswordChange(true)
                .allowMultipleLogins(true)
                .unlimitedAccessHours(true)
                .build();
        user.setTenantId("tenant-teste");
        userRepository.save(user);
        // conceda aqui as permissões do recurso (perfil/grupo) que o teste exige
    }

    @Test
    void semTokenDa401() throws Exception {
        mockMvc.perform(get("/api/v1/pedidos")).andExpect(status().isUnauthorized());
    }

    @Test
    void semPermissaoDa403() throws Exception {
        mockMvc.perform(get("/api/v1/pedidos").header("Authorization", "Bearer " + login()))
                .andExpect(status().isForbidden());
    }

    private String login() throws Exception {
        var resposta = mockMvc.perform(post("/api/v1/auth/authenticate")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(json.writeValueAsString(
                                Map.of("email", "usuario@acme.com", "password", "senha-de-teste"))))
                .andExpect(status().isOk())
                .andReturn();
        return json.readTree(resposta.getResponse().getContentAsString()).get("access_token").asText();
    }
}
```

`UserEntity.isAdministrator(true)` libera tudo — útil para testar o fluxo, inútil para testar a permissão. O
`ObjectMapper` é o do Jackson 3 (`tools.jackson.databind`), o que o Spring Boot 4 configura.

## Testando multi-tenancy

O tenant da requisição vem do token (o do usuário que fez login) ou do cabeçalho `X-TENANT-ID`; fora de requisição,
de `ArchbaseTenantContext.setTenantId(...)`. Não existe anotação de tenant simulado no Archbase.

Um teste de isolamento só prova alguma coisa se olhar **de qual tenant** o dado vem, não só quem o acessa: grave em
um tenant e confira que o outro não lê.

```java
@Test
void tenantsNaoSeEnxergam() {
    emTenant("tenant-a", () -> produtoRepository.save(new Produto("Só do A")));

    long noB = emTenant("tenant-b", () -> produtoRepository.count());

    assertThat(noB).isZero();
}

private <T> T emTenant(String tenant, Supplier<T> acao) {
    ArchbaseTenantContext.setTenantId(tenant);
    try {
        return acao.get();
    } finally {
        ArchbaseTenantContext.clear();
    }
}
```

O tenant do Hibernate é lido quando a sessão **abre**. Por isso o teste acima não é `@Transactional`: dentro de uma
transação aberta, trocar `ArchbaseTenantContext` não troca o tenant da sessão. Use usuários com senhas diferentes em
cada tenant ao testar login — com a mesma senha, um login que cai no tenant errado ainda responde 200.

## Testes de arquitetura

```java
import br.com.archbase.architecture.rules.core.ArchbaseRuleProfiles;

class ArquiteturaTest {

    @Test
    void segueOsPadroesDoArchbase() {
        ArchbaseRuleProfiles.multitenantRestApi("com.acme.app").check();
    }
}
```

Confira que o ArchUnit resolvido é o 1.4.2 (`mvn dependency:tree -Dincludes=com.tngtech.archunit`): a 1.0.1 não lê
bytecode Java 25 e as regras passam sem examinar nada. Detalhes em
[archbase-architecture-rules](/docs/modulos/architecture-rules).

## Boas práticas

| Prática | Descrição |
|---|---|
| Domínio primeiro | Regras de negócio testadas sem Spring, rápidas |
| Integração para o que o mock não vê | JPA, tenant, filtros, `@Transactional`, propriedades obrigatórias |
| Segurança com login real | `@HasPermission` só é exercitado com `UserEntity` no banco |
| Dois tenants em todo teste de isolamento | Verifique de qual tenant vem o dado |
| H2 só em escopo `test` | Declarado pela aplicação |
| Limpe o estado global | `ArchbaseTenantContext.clear()`, `EntityFixture.clear()` |

## Próximos passos

- [archbase-test-utils](/docs/modulos/test-utils)
- [archbase-architecture-rules](/docs/modulos/architecture-rules)
- [Configuração de segurança](/docs/guias/security-setup)
