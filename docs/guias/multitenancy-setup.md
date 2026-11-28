---
title: Configuração Multi-Tenancy
sidebar_position: 6
---

# Configuração multi-tenancy

Multi-tenancy deixa vários clientes (tenants) usarem a mesma aplicação e o mesmo banco com os dados separados. O
Archbase faz isso de **um jeito só**: uma coluna `TENANT_ID` em cada tabela, preenchida e filtrada pelo `@TenantId` do
Hibernate. Esquema ou banco separado por tenant não são suportados. A referência completa está em
[archbase-multitenancy](/docs/modulos/multitenancy).

## 1. Dependência

O `archbase-starter` já inclui multi-tenancy, segurança e o core:

```xml
<dependency>
    <groupId>br.com.archbase</groupId>
    <artifactId>archbase-starter</artifactId>
    <version>3.5.0</version>
</dependency>
```

Sem segurança, use `archbase-starter-core` + `archbase-starter-multitenancy` (mesma versão).

## 2. Propriedades

```properties
# Liga o interceptor de requisição e a propagação para @Async (padrão true)
archbase.multitenancy.enabled=true

# Tenant usado quando a operação não traz nenhum
archbase.app.tenant.default.id=principal

# Recomendado em produção: operação sem tenant vira erro em vez de cair no tenant padrão
archbase.app.tenant.fail-on-missing=true

# Recomendado em produção: tenant só por cabeçalho, nunca na URL
archbase.app.tenant.accept-query-param=false

# Leva o usuário autenticado para o @Async (padrão true)
archbase.multitenancy.async.propagate-security-context=true
```

Os padrões de `fail-on-missing` (`false`) e `accept-query-param` (`true`) preservam o comportamento antigo. Com
`fail-on-missing=false`, uma operação sem tenant lê e grava no tenant padrão sem erro nenhum.

O cabeçalho é sempre `X-TENANT-ID` (e `X-COMPANY-ID` para a empresa). Não há propriedade para trocar o nome, e o
framework não resolve tenant por subdomínio.

## 3. Entidade

```java
import br.com.archbase.ddd.domain.base.TenantPersistenceEntityBase;
import jakarta.persistence.Column;
import jakarta.persistence.Entity;
import jakarta.persistence.Table;

import java.math.BigDecimal;

@Entity
@Table(name = "PRODUTO")
public class Produto extends TenantPersistenceEntityBase {

    @Column(name = "NOME", nullable = false)
    private String nome;

    @Column(name = "PRECO", precision = 15, scale = 2)
    private BigDecimal preco;

    protected Produto() {
    }

    public Produto(String nome, BigDecimal preco) {
        this.nome = nome;
        this.preco = preco;
    }

    public String getNome() { return nome; }
    public BigDecimal getPreco() { return preco; }
}
```

Não há campo nem setter de tenant para chamar: o Hibernate preenche `TENANT_ID` ao inserir. O repositório é o de
sempre (`ArchbaseCommonJpaRepository<Produto, String, Long>`); não existe repositório específico para tenant.

Tabela correspondente (Flyway):

```sql
CREATE TABLE PRODUTO (
    ID                      VARCHAR(40)  PRIMARY KEY,
    CODIGO                  VARCHAR(40),
    VERSAO                  BIGINT,
    DH_CRIACAO              TIMESTAMP,
    USUARIO_CRIOU           VARCHAR(255),
    DH_ATUALIZACAO          TIMESTAMP,
    ULTIMO_USUARIO_ALTEROU  VARCHAR(255),
    TENANT_ID               VARCHAR(40),
    NOME                    VARCHAR(255) NOT NULL,
    PRECO                   NUMERIC(15,2)
);

CREATE INDEX IDX_PRODUTO_TENANT ON PRODUTO (TENANT_ID);
```

Toda consulta da entidade leva `TENANT_ID = ?`: o índice começa por ela. Restrições `UNIQUE` de negócio também
precisam incluir `TENANT_ID` (`UNIQUE (TENANT_ID, CODIGO)`), senão dois tenants não podem ter o mesmo código.

## 4. Como o tenant chega

![Tenant: da requisição à sessão do Hibernate](/img/tenant-resolution.svg)

```http
GET /api/v1/produtos HTTP/1.1
Authorization: Bearer eyJhbGciOi...
X-TENANT-ID: acme
X-COMPANY-ID: 7
```

- Com o `archbase-security`, o filtro JWT trata o tenant antes de tudo: o tenant do token vence, e um `X-TENANT-ID`
  diferente do token é recusado com 403. Sem cabeçalho, entra o `archbase.app.tenant.default.id`.
- O `ArchbaseTenantRequestInterceptor` lê os mesmos cabeçalhos e limpa o contexto ao fim da requisição.
- Dentro do código, leia o tenant com `ArchbaseTenantContext.getTenantId()`.

## Quando o tenant é fixado

Este é o ponto que mais causa defeito: **o Hibernate lê o tenant quando a sessão abre**, e a sessão fica com ele.
Mudar `ArchbaseTenantContext` depois não tem efeito.

A sessão já está aberta:

- em todo método `@Transactional` (abre na entrada);
- durante a requisição inteira com `spring.jpa.open-in-view=true`, o padrão do Spring Boot — e as transações
  reaproveitam essa sessão, inclusive `REQUIRES_NEW`.

Isto **não** funciona:

```java
@Transactional
public void copiarParaOutroTenant(String destino) {
    List<Produto> produtos = repository.findAll();
    ArchbaseTenantContext.setTenantId(destino);   // a sessão continua no tenant de origem
    produtos.forEach(p -> repository.save(new Produto(p.getNome(), p.getPreco())));   // grava na origem
}
```

O que funciona é abrir uma sessão **depois** de pôr o tenant — chamar um método `@Transactional` de **outro bean**
(para passar pelo proxy) depois do `setTenantId`, num ponto onde ainda não há sessão aberta:

```java
@Component
public class FechamentoDiario {

    private final FechamentoService fechamento;   // métodos @Transactional
    private final List<String> tenants;

    public FechamentoDiario(FechamentoService fechamento, @Value("${app.tenants}") List<String> tenants) {
        this.fechamento = fechamento;
        this.tenants = tenants;
    }

    @Scheduled(cron = "0 0 2 * * *")
    public void executar() {          // sem @Transactional aqui
        for (String tenant : tenants) {
            ArchbaseTenantContext.setTenantId(tenant);
            try {
                fechamento.fecharDia();   // a sessão abre aqui, já com o tenant
            } finally {
                ArchbaseTenantContext.clear();
            }
        }
    }
}
```

Em job, listener ou `@Async` não há open-in-view, então o padrão acima basta. Dentro de uma requisição HTTP com
open-in-view ligado, não basta: se a aplicação troca de tenant no meio da requisição, desligue
`spring.jpa.open-in-view`.

## 5. Tarefas assíncronas

O `archbase-starter-multitenancy` registra um `TaskDecorator` (`ArchbaseTenantAwareTaskDecorator`) que copia tenant,
empresa e usuário autenticado para a thread da tarefa. Ele é aplicado ao executor de fallback do `@Async`, ao
`applicationTaskExecutor` do Boot e ao `threadPoolTaskExecutor` do starter-core. Executor declarado pela aplicação
precisa recebê-lo:

```java
@Bean
ThreadPoolTaskExecutor emailExecutor() {
    ThreadPoolTaskExecutor executor = new ThreadPoolTaskExecutor();
    executor.setCorePoolSize(2);
    executor.setThreadNamePrefix("email-");
    executor.setTaskDecorator(new ArchbaseTenantAwareTaskDecorator(true));
    executor.initialize();
    return executor;
}

@Async("emailExecutor")
public void enviarConfirmacao(String pedidoId) {
    String tenant = ArchbaseTenantContext.getTenantId();   // o da thread que chamou
    // ...
}
```

## 6. Isolamento por empresa (opcional)

Para separar dados de empresas dentro do mesmo tenant, estenda `CompanyPersistenceEntityBase` em vez de
`TenantPersistenceEntityBase`. A empresa vem do `X-COMPANY-ID`:

- na **criação**, o registro recebe a empresa do contexto;
- na **atualização**, a empresa não muda (só é preenchida se o registro ainda não tinha);
- nas **consultas** feitas por repositório com empresa no contexto, o filtro `companyFilter` restringe a
  `COMPANY_ID`; sem empresa no contexto, vê todas as empresas do tenant.

`CompanyPersistenceEntityBase` usa outros nomes de coluna (`CODE`, `VERSION`, `CREATION_DATE`...) e não preenche os
usuários de criação e alteração. Para conferir se o usuário pode usar a empresa pedida, veja
`archbase.security.company.validation` em [archbase-multitenancy](/docs/modulos/multitenancy#com-o-archbase-security).

## 7. Testes

```java
@SpringBootTest
class ProdutoIsolamentoTest {

    @Autowired
    ProdutoRepository repository;

    @AfterEach
    void limpar() {
        ArchbaseTenantContext.clear();
    }

    @Test
    void cadaTenantVeSoOsSeus() {
        ArchbaseTenantContext.setTenantId("tenant-a");
        repository.save(new Produto("Só do A", BigDecimal.ONE));

        ArchbaseTenantContext.setTenantId("tenant-b");
        repository.save(new Produto("Só do B", BigDecimal.TEN));

        ArchbaseTenantContext.setTenantId("tenant-a");
        assertThat(repository.findAll()).extracting("nome").containsExactly("Só do A");

        ArchbaseTenantContext.setTenantId("tenant-b");
        assertThat(repository.findAll()).extracting("nome").containsExactly("Só do B");
    }
}
```

- **Não** anote o teste com `@Transactional`: a sessão abriria no início com o primeiro tenant, e todas as chamadas
  ficariam nele. Sem a anotação, cada chamada do repositório abre a própria sessão.
- Use dados **diferentes** em cada tenant (nome, senha, código). Com dados iguais, um teste que caiu no tenant errado
  passa do mesmo jeito.
- `@WithMockArchbaseUser` (do `archbase-test-utils`) não preenche o `ArchbaseTenantContext`: o tenant fica só no
  principal.

Pela API, mande o cabeçalho:

```java
mockMvc.perform(get("/api/v1/produtos").header("X-TENANT-ID", "tenant-a"))
       .andExpect(status().isOk());
```

## Checklist

| Item | Por quê |
|---|---|
| Entidades de tenant estendem `TenantPersistenceEntityBase` | Sem `@TenantId`, não há isolamento |
| `archbase.app.tenant.fail-on-missing=true` em produção | Sem tenant vira erro, não leitura do tenant padrão |
| `archbase.app.tenant.accept-query-param=false` em produção | Tenant na URL vai para logs e `Referer` |
| `TENANT_ID` no início dos índices e nas restrições únicas | Toda consulta filtra por ele |
| Condição de tenant explícita em SQL nativo | O `@TenantId` não chega ao SQL nativo |
| Tenant posto antes de a sessão abrir | Depois, não tem efeito |
| Executores próprios com `ArchbaseTenantAwareTaskDecorator` | Sem ele, o `@Async` roda sem tenant |
| Chaves de cache com o tenant | O cache não sabe de tenant |

## Próximos passos

- [archbase-multitenancy](/docs/modulos/multitenancy)
- [Configuração de segurança](/docs/guias/security-setup)
- [Testes](/docs/guias/testing)
