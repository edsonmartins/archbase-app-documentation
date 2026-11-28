---
title: Quick Start
sidebar_position: 2
---

# Quick Start

Este guia cria uma API de produtos com o Archbase em duas etapas: primeiro só com o `archbase-starter-core`
(persistência, RSQL e validação, sem login), depois com o `archbase-starter` completo (JWT, `@HasPermission` e
tenant).

## Criar o projeto

1. Em [start.spring.io](https://start.spring.io), escolha **Maven**, **Java 25** e **Spring Boot 4.1.x**.
2. Dependências: **Spring Web**, **Lombok** e o driver do seu banco (aqui, **PostgreSQL Driver**).
3. Gere e extraia o projeto.

## Adicionar o Archbase

```xml title="pom.xml"
<dependencies>
    <dependency>
        <groupId>br.com.archbase</groupId>
        <artifactId>archbase-starter-core</artifactId>
        <version>3.5.0</version>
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
    <dependency>
        <groupId>org.projectlombok</groupId>
        <artifactId>lombok</artifactId>
        <optional>true</optional>
    </dependency>
</dependencies>
```

O `archbase-starter-core` traz Spring Data JPA, Hibernate, QueryDSL, RSQL e a validação fluente. Não traz driver de
banco nem servidor web.

## Configurar a aplicação

```yaml title="src/main/resources/application.yml"
spring:
  application:
    name: minha-primeira-app
  datasource:
    url: jdbc:postgresql://localhost:5432/meudb
    username: usuario
    password: senha
  jpa:
    hibernate:
      ddl-auto: update
    show-sql: true

archbase:
  app:
    jpa:
      entities: com.exemplo.domain
      repositories: com.exemplo.repository
```

O starter declara um `@EntityScan` próprio, e por isso o Spring Boot deixa de procurar entidades no pacote da
aplicação: `archbase.app.jpa.entities` informa onde estão as suas. `archbase.app.jpa.repositories` registra cada
interface do pacote com a implementação `CommonArchbaseJpaRepository`, necessária para os métodos extras de
`ArchbaseCommonJpaRepository`.

## Criar uma entidade

```java title="src/main/java/com/exemplo/domain/Produto.java"
package com.exemplo.domain;

import br.com.archbase.ddd.domain.base.PersistenceEntityBase;
import jakarta.persistence.Column;
import jakarta.persistence.Entity;
import jakarta.persistence.Table;
import lombok.Getter;
import lombok.Setter;

import java.math.BigDecimal;

@Entity
@Table(name = "PRODUTO")
@Getter
@Setter
public class Produto extends PersistenceEntityBase {

    @Column(name = "NOME", nullable = false)
    private String nome;

    @Column(name = "PRECO", nullable = false)
    private BigDecimal preco;

    @Column(name = "ESTOQUE")
    private Integer estoque;

    public Produto() {
        // o construtor da base gera o id (UUID em String), VERSAO = 1 e DH_CRIACAO = agora
    }

    public Produto(String nome, BigDecimal preco, Integer estoque) {
        this.nome = nome;
        this.preco = preco;
        this.estoque = estoque;
    }
}
```

`PersistenceEntityBase` não é genérica: o id é `String` e as colunas `ID`, `CODIGO`, `VERSAO` (`@Version`),
`DH_CRIACAO`, `USUARIO_CRIOU`, `DH_ATUALIZACAO` e `ULTIMO_USUARIO_ALTEROU` são herdadas. `DH_ATUALIZACAO` não é
preenchida automaticamente.

## Criar a validação

```java title="src/main/java/com/exemplo/domain/ProdutoValidator.java"
package com.exemplo.domain;

import br.com.archbase.validation.fluentvalidator.AbstractArchbaseValidator;

import java.math.BigDecimal;
import java.util.Objects;

import static br.com.archbase.validation.fluentvalidator.predicate.LogicalPredicate.not;
import static br.com.archbase.validation.fluentvalidator.predicate.StringPredicate.stringEmptyOrNull;

public class ProdutoValidator extends AbstractArchbaseValidator<Produto> {

    @Override
    public void rules() {
        ruleFor(Produto::getNome)
            .must(not(stringEmptyOrNull()))
            .withMessage("Nome é obrigatório")
            .withFieldName("nome");

        ruleFor(Produto::getPreco)
            .must(Objects::nonNull)
            .withMessage("Preço é obrigatório")
            .withFieldName("preco");

        ruleFor(Produto::getPreco)
            .must(preco -> preco == null || preco.compareTo(BigDecimal.ZERO) > 0)
            .withMessage("Preço deve ser positivo")
            .withFieldName("preco");
    }
}
```

## Criar o repositório

```java title="src/main/java/com/exemplo/repository/ProdutoRepository.java"
package com.exemplo.repository;

import br.com.archbase.ddd.infraestructure.persistence.jpa.repository.ArchbaseCommonJpaRepository;
import com.exemplo.domain.Produto;

public interface ProdutoRepository extends ArchbaseCommonJpaRepository<Produto, String, Long> {
    // CRUD do Spring Data, JpaSpecificationExecutor (RSQL), QueryDSL e findAll(String filtro, Pageable)
    // O terceiro parâmetro (Long) é o tipo do número de revisão do Envers
}
```

## Criar o serviço

```java title="src/main/java/com/exemplo/service/ProdutoService.java"
package com.exemplo.service;

import br.com.archbase.query.rsql.jpa.ArchbaseRSQLJPASupport;
import br.com.archbase.validation.fluentvalidator.context.ArchbaseValidationResult;
import com.exemplo.domain.Produto;
import com.exemplo.domain.ProdutoValidator;
import com.exemplo.repository.ProdutoRepository;
import org.springframework.data.domain.Page;
import org.springframework.data.domain.Pageable;
import org.springframework.data.jpa.domain.Specification;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.util.NoSuchElementException;

@Service
public class ProdutoService {

    private final ProdutoRepository repository;

    public ProdutoService(ProdutoRepository repository) {
        this.repository = repository;
    }

    @Transactional
    public Produto criar(Produto produto) {
        validar(produto);
        return repository.save(produto);
    }

    public Produto buscarPorId(String id) {
        return repository.findById(id)
                .orElseThrow(() -> new NoSuchElementException("Produto não encontrado: " + id));
    }

    /** filtro em RSQL, por exemplo {@code nome==*notebook*;preco=gt=1000} */
    public Page<Produto> buscar(String filtro, Pageable pageable) {
        Specification<Produto> spec = (filtro == null || filtro.isBlank())
                ? Specification.unrestricted()
                : ArchbaseRSQLJPASupport.toSpecification(filtro);
        return repository.findAll(spec, pageable);
    }

    @Transactional
    public Produto atualizar(String id, Produto dados) {
        Produto produto = buscarPorId(id);
        produto.setNome(dados.getNome());
        produto.setPreco(dados.getPreco());
        produto.setEstoque(dados.getEstoque());
        validar(produto);
        return repository.save(produto);
    }

    @Transactional
    public void remover(String id) {
        repository.deleteById(id);
    }

    private void validar(Produto produto) {
        ArchbaseValidationResult resultado = new ProdutoValidator().validate(produto);
        if (!resultado.isValid()) {
            throw new IllegalArgumentException(resultado.getErrors().toString());
        }
    }
}
```

## Criar o controller

```java title="src/main/java/com/exemplo/controller/ProdutoController.java"
package com.exemplo.controller;

import com.exemplo.domain.Produto;
import com.exemplo.service.ProdutoService;
import org.springframework.data.domain.Page;
import org.springframework.data.domain.Pageable;
import org.springframework.http.HttpStatus;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.*;

@RestController
@RequestMapping("/api/produtos")
public class ProdutoController {

    private final ProdutoService service;

    public ProdutoController(ProdutoService service) {
        this.service = service;
    }

    @PostMapping
    public ResponseEntity<Produto> criar(@RequestBody Produto produto) {
        return ResponseEntity.status(HttpStatus.CREATED).body(service.criar(produto));
    }

    @GetMapping("/{id}")
    public Produto buscarPorId(@PathVariable String id) {
        return service.buscarPorId(id);
    }

    @GetMapping
    public Page<Produto> buscar(@RequestParam(required = false) String filter, Pageable pageable) {
        return service.buscar(filter, pageable);
    }

    @PutMapping("/{id}")
    public Produto atualizar(@PathVariable String id, @RequestBody Produto produto) {
        return service.atualizar(id, produto);
    }

    @DeleteMapping("/{id}")
    public ResponseEntity<Void> remover(@PathVariable String id) {
        service.remover(id);
        return ResponseEntity.noContent().build();
    }
}
```

Expor a entidade JPA diretamente no controller simplifica o exemplo; numa aplicação real, use DTOs.

## Executar e testar

```bash
mvn spring-boot:run
```

```bash
# Criar
curl -X POST http://localhost:8080/api/produtos \
  -H "Content-Type: application/json" \
  -d '{"nome": "Notebook Gamer", "preco": 4500.00, "estoque": 10}'

# Listar com filtro RSQL (curinga * e comparação)
curl "http://localhost:8080/api/produtos?filter=nome==*Notebook*;preco=gt=1000&page=0&size=20"

# Buscar, atualizar, remover
curl http://localhost:8080/api/produtos/{id}
curl -X PUT http://localhost:8080/api/produtos/{id} \
  -H "Content-Type: application/json" \
  -d '{"nome": "Notebook Gamer Pro", "preco": 5000.00, "estoque": 8}'
curl -X DELETE http://localhost:8080/api/produtos/{id}
```

O tamanho de página aceito é limitado por `archbase.rsql.max-page-size` (padrão `1000`).

## Adicionar segurança e tenant

Troque `archbase-starter-core` por `archbase-starter` no `pom.xml` e acrescente as propriedades obrigatórias, que não
têm valor padrão:

```yaml title="src/main/resources/application.yml"
archbase:
  app:
    jpa:
      entities: com.exemplo.domain
      repositories: com.exemplo.repository
    tenant:
      default:
        id: archbase
  security:
    scan-packages: com.exemplo
    jwt:
      secret-key: ${JWT_SECRET}         # openssl rand -base64 48
      token-expiration: 3600000
      refresh-expiration: 604800000
    whitelist: ""                       # nenhuma rota pública além das do framework
    cors:
      allowed-origins: http://localhost:3000
      allowed-methods: GET,POST,PUT,PATCH,DELETE,OPTIONS
      allowed-headers: "*"
      allow-credentials: true
```

Na subida, o framework cria as tabelas de segurança que faltam (`archbase.security.schema.mode=apply`, padrão).
Toda rota passa a exigir autenticação (`Authorization: Bearer <token>`). Para exigir permissão por operação, anote os
**métodos** do controller; `@HasPermission` não compila na classe:

```java
import br.com.archbase.security.annotation.ArchbaseResource;
import br.com.archbase.security.annotation.HasPermission;

@RestController
@RequestMapping("/api/produtos")
@ArchbaseResource(value = "PRODUTO", description = "Produtos")
public class ProdutoController {

    @GetMapping
    @HasPermission(action = "VIEW", description = "Consultar produtos")
    public Page<Produto> buscar(@RequestParam(required = false) String filter, Pageable pageable) {
        return service.buscar(filter, pageable);
    }

    @PostMapping
    @HasPermission(action = "CREATE", description = "Cadastrar produto")
    public ResponseEntity<Produto> criar(@RequestBody Produto produto) {
        return ResponseEntity.status(HttpStatus.CREATED).body(service.criar(produto));
    }
}
```

Para separar os dados por tenant, a entidade passa a estender `TenantPersistenceEntityBase` (coluna `TENANT_ID` com
`@TenantId`). O tenant vem do token ou do cabeçalho `X-TENANT-ID`.

:::warning
`@PermitAll`, `@RolesAllowed` e `@Secured` **não têm efeito**: só a segurança de método `prePost` está ligada. Rota
pública vai em `archbase.security.whitelist`.
:::

## Estrutura do projeto

```
meu-projeto/
├── src/main/
│   ├── java/com/exemplo/
│   │   ├── domain/           # Entidades e validadores
│   │   │   ├── Produto.java
│   │   │   └── ProdutoValidator.java
│   │   ├── repository/       # Repositórios
│   │   │   └── ProdutoRepository.java
│   │   ├── service/          # Serviços de aplicação
│   │   │   └── ProdutoService.java
│   │   └── controller/       # Controllers REST
│   │       └── ProdutoController.java
│   └── resources/
│       └── application.yml
└── pom.xml
```

## Próximos passos

- [Estrutura do Projeto](/docs/getting-started/project-structure) - Organização hexagonal
- [Conceitos DDD](/docs/conceitos/ddd) - Fundamentos
- [Criando Entidades](/docs/guias/creating-entities) - Padrões de entidade
- [Usando RSQL](/docs/guias/using-rsql) - Sintaxe e operadores

## Recursos adicionais

- [Spring Initializr](https://start.spring.io)
- [Documentação Spring Boot](https://spring.io/projects/spring-boot)
- [GitHub Archbase](https://github.com/edsonmartins/archbase-app-framework)
