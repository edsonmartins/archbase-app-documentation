---
title: archbase-architecture-rules
sidebar_position: 18
---

# archbase-architecture-rules

Regras de arquitetura prontas, sobre [Taikai](https://github.com/enofex/taikai) 1.63.0 e ArchUnit 1.4.2, para rodar
em testes JUnit da aplicação: convenções DDD e Spring do Archbase, nomenclatura, segurança, multitenancy, modelagem de
agregados e os estilos declarados com as anotações de [archbase-architecture](/docs/modulos/archbase-architecture).

É biblioteca de teste: não tem auto-configuração, bean nem propriedade.

## Instalação

```xml
<dependency>
    <groupId>br.com.archbase</groupId>
    <artifactId>archbase-architecture-rules</artifactId>
    <version>4.1.1</version>
    <scope>test</scope>
</dependency>
```

Traz Taikai, `archunit` e `archunit-junit5` 1.4.2, `archbase-domain-driven-design-spec`, `archbase-architecture`,
`spring-web`, `jakarta.persistence-api` e `junit-jupiter-api`. `archbase-security`, `archbase-multitenancy` e
`archbase-shared-kernel` são opcionais (não vêm junto).

:::warning Versão do ArchUnit
O pom raiz gerencia `archunit` em 1.4.2. Até a 3.5.1 gerenciava 1.0.1, que não lê bytecode Java 25: importava zero
classes e as regras **passavam sem examinar nada**. Se o seu projeto fixa outra versão (ou outra dependência traz uma
antiga), confira com:

```bash
mvn dependency:tree -Dincludes=com.tngtech.archunit
```
:::

## Uso

### API fluente

```java
import br.com.archbase.architecture.rules.core.ArchbaseArchitectureRules;
import org.junit.jupiter.api.Test;

class ArquiteturaTest {

    @Test
    void segueOsPadroes() {
        ArchbaseArchitectureRules.forNamespace("com.acme.app")
            .withDddRules()
            .withSpringRules()
            .withNamingRules()
            .withSecurityRules()
            .withArchitectureStyleRules(ArchbaseArchitectureRules.ArchitectureStyle.LAYERED)
            .checkAll(true)
            .check();
    }
}
```

`check()` monta um `Taikai` com o `namespace` e `failOnEmpty` (padrão `true`) e chama `check()`, que para no
primeiro erro, ou — com `checkAll(true)` — `checkAll()`, que reúne todos os erros. O padrão de `checkAll` é `false`.

Outros métodos:

| Método | O que faz |
|---|---|
| `addRule(TaikaiRule)` | Acrescenta uma regra própria |
| `failOnEmpty(boolean)` | `false` não falha quando o namespace não tem classes |
| `importClasses()` | Devolve as `JavaClasses` do namespace (sem testes) para regras ArchUnit avulsas |

### O que cada grupo liga

Sempre, em qualquer `check()`: as regras Java do Taikai `noUsageOfDeprecatedAPIs`,
`classesShouldImplementHashCodeAndEquals` e `imports.shouldHaveNoCycles`.

| Método | Regras |
|---|---|
| `withDddRules()` | `@Entity` atribuível a `PersistenceEntityBase`; interface `*Repository` estende o `Repository` do Archbase ou do Spring Data; repositório sem métodos derivados (`findBy*`, `countBy*`, `...OrderBy...` etc.) nem `@Query`; nada em `..domain..` depende de `..infrastructure..`; `@Entity` em `..domain..`, `..entity..`, `..persistence..` ou `..model..` |
| `withSpringRules()` | Taikai: sem `@Autowired` em campo; controllers com `@RestController`, nome `*Controller`, sem depender de outro controller; services `*Service`, sem depender de controller; repositories `*Repository`, sem depender de service; configurações `*Configuration`. Mais: controller não depende de `@Repository`; controller só depende de `java..`, `jakarta..`, `org.springframework..`, `org.slf4j..`, `io.swagger..`, `..dto..`, `..service..`, `..exception..`, `br.com.archbase..` |
| `withNamingRules()` | Taikai: interface sem prefixo `I`, constantes, pacotes. Mais: nada termina em `Impl`; classe em `..dto..` termina em `DTO`/`Dto`; exceção termina em `Exception`; classe em `..test..`/`..tests..` termina em `Test`, `Tests` ou `IT` |
| `withSecurityRules()` | Endpoints de `@RestController` com segurança que o Archbase aplica (ver [Regras de segurança](#regras-de-segurança)) |
| `withMultitenancyRules()` | `@Entity` atribuível a `TenantPersistenceEntityBase` |
| `withTestRules()` | Taikai JUnit 5: classe sem `@Disabled`; método de teste com asserção ou verificação |
| `withAllRules()` | Os seis acima. **Não** inclui agregados nem estilos |
| `withAggregateRules()` | `ArchbaseAggregateRules`: entidade (`Entity<A, ID>`) só aparece em campo do agregado `A`; tipo de domínio não guarda referência direta a raiz de agregado (`AggregateRoot` ou `@DomainAggregateRoot`), só id ou associação. Coleções, `Optional`, valores de `Map` e arrays são desembrulhados |
| `withArchitectureStyleRules(ArchitectureStyle...)` | `ArchbaseArchitectureStyleRules`: `LAYERED`, `LAYERED_STRICT`, `ONION_CLASSICAL`, `ONION_SIMPLIFIED`, `HEXAGONAL` |

### Repositórios sem métodos derivados

A regra de `withDddRules()` recusa `findBy*`, `countBy*` e `@Query` no repositório. O filtro vem de fora da interface,
por RSQL, `Specification` ou QueryDSL:

```java
// Violação
public interface ProdutoRepository extends ArchbaseCommonJpaRepository<Produto, String, Long> {
    Optional<Produto> findBySku(String sku);

    @Query("select p from Produto p where p.ativo = true")
    List<Produto> findAtivos();
}

// Aceito: a interface não declara consultas; o filtro é montado no serviço
Specification<Produto> spec = ArchbaseRSQLJPASupport.toSpecification("sku==ABC-1");
Optional<Produto> produto = produtoRepository.findOne(spec);
```

Se o projeto usa métodos derivados de propósito, não ligue `withDddRules()` inteiro: monte as regras desejadas com os
métodos estáticos de `ArchbaseDddRules` (ver [Regras avulsas](#regras-avulsas)).

### Regras de segurança

`withSecurityRules()` liga duas regras de `ArchbaseSpringRules`:

- **`controllerMethodsShouldHaveSecurityAnnotations()`** — todo método público não estático de `@RestController` tem
  `@HasPermission` ou `@PreAuthorize` no método, ou `@RequireProfile`/`@RequireRole`/`@RequirePersona` no método ou
  na classe;
- **`restEndpointsShouldHaveExplicitSecurity()`** — a classe passa se tiver `@RequireProfile`/`@RequireRole`/
  `@RequirePersona`, se o nome contiver `Public`, ou se todos os métodos públicos tiverem uma das anotações acima.

`@PermitAll`, `@RolesAllowed` e `@Secured` **não contam**: o Archbase só liga a segurança de método `prePost`, então
essas anotações são ignoradas e o endpoint fica protegido só pela cadeia de filtros. Até a 3.5.1 a regra de método
aceitava `@PermitAll`, e a de classe só passava com uma anotação ignorada ou com `Public` no nome.

Note que a regra de método vale também para controllers com `Public` no nome: um controller público precisa de
`@PreAuthorize("permitAll()")` (ou outra anotação aceita) em cada método para passar nas duas.

`@HasPermission` é `@Target(METHOD)` — não compila na classe:

```java
@RestController
@RequestMapping("/api/v1/produtos")
class ProdutoController {

    @GetMapping
    @HasPermission(action = "VIEW", resource = "PRODUTO", description = "Listar produtos")
    ResponseEntity<Page<ProdutoDto>> listar(Pageable pageable) { ... }

    @PostMapping
    @HasPermission(action = "CREATE", resource = "PRODUTO", description = "Criar produto")
    ResponseEntity<ProdutoDto> criar(@Valid @RequestBody ProdutoDto dto) { ... }
}
```

Quem libera uma rota sem autenticação em tempo de execução é `archbase.security.whitelist`; as regras de arquitetura
só conferem as anotações.

### Regras de estilo

O tipo pega a anotação mais próxima (o próprio tipo, depois o pacote e os pacotes pais); tipo sem anotação na cadeia
é ignorado, então ligar a regra num projeto sem as anotações não acusa nada. O desenho e as anotações estão em
[archbase-architecture](/docs/modulos/archbase-architecture).

- Camadas (`LAYERED`): só dependência para a mesma camada ou para baixo. `LAYERED_STRICT`: só a imediatamente abaixo.
- Onion (`ONION_CLASSICAL`, `ONION_SIMPLIFIED`): anel interno não depende de externo.
- Hexagonal (`HEXAGONAL`): aplicação e portas não dependem de adaptadores; adaptador primário e secundário não
  dependem um do outro (`@Adapter` genérico fica isento disso).

## Perfis (`ArchbaseRuleProfiles`)

Todos com `checkAll(true)`.

| Perfil | Grupos |
|---|---|
| `multitenantRestApi(ns)` | DDD, Spring, nomenclatura, segurança, multitenancy |
| `simpleRestApi(ns)` | DDD, Spring, nomenclatura, segurança |
| `simpleService(ns)` | DDD, Spring, nomenclatura |
| `domainOnly(ns)` | DDD, nomenclatura |
| `strict(ns)` | `withAllRules()` |
| `lenient(ns)` | Nomenclatura, com `failOnEmpty(false)` |

```java
import br.com.archbase.architecture.rules.core.ArchbaseRuleProfiles;

@Test
void arquitetura() {
    ArchbaseRuleProfiles.multitenantRestApi("com.acme.app").check();
}
```

Os perfis devolvem o `ArchbaseArchitectureRules`; dá para acrescentar grupos antes do `check()`
(`.withAggregateRules()`, `.withArchitectureStyleRules(...)`).

## Classe base

`br.com.archbase.architecture.rules.test.ArchbaseArchitectureTest` é abstrata e já tem o `@Test`. Implemente
`getBasePackage()`. DDD, Spring e nomenclatura vêm ligados; segurança, multitenancy e testes, desligados — sobrescreva
`enableSecurityRules()`, `enableMultitenancyRules()`, `enableTestRules()` etc. `failOnEmpty()` e `checkAll()` são
`true`. `configureCustomRules(rules)` é o gancho para o resto.

```java
import br.com.archbase.architecture.rules.core.ArchbaseArchitectureRules;
import br.com.archbase.architecture.rules.test.ArchbaseArchitectureTest;
import com.enofex.taikai.TaikaiRule;
import com.tngtech.archunit.lang.syntax.ArchRuleDefinition;

class VendaxArchitectureTest extends ArchbaseArchitectureTest {

    @Override
    protected String getBasePackage() {
        return "com.vendax";
    }

    @Override
    protected boolean enableSecurityRules() {
        return true;
    }

    @Override
    protected boolean enableMultitenancyRules() {
        return true;
    }

    @Override
    protected void configureCustomRules(ArchbaseArchitectureRules rules) {
        rules.withAggregateRules();
        rules.addRule(TaikaiRule.of(
            ArchRuleDefinition.classes()
                .that().resideInAPackage("..usecase..")
                .should().haveSimpleNameEndingWith("UseCase")));
    }
}
```

## Regras avulsas

`ArchbaseDddRules`, `ArchbaseSpringRules`, `ArchbaseNamingRules`, `ArchbaseAggregateRules` e
`ArchbaseArchitectureStyleRules` expõem cada regra como método estático que devolve `ArchRule`, inclusive algumas que
nenhum grupo liga: `aggregatesShouldNotReferenceOtherAggregatesDirectly`, `domainShouldNotHaveCyclicDependencies`,
`controllersShouldBePackagePrivate`, `enumsShouldResideInCorrectPackages`, `mappersShouldEndWithMapper`,
`adaptersShouldEndWithAdapter`, `portsShouldEndWithPort`, `valueObjectsShouldResideInCorrectPackages`.

```java
ArchbaseArchitectureRules.forNamespace("com.acme.app")
    .withSpringRules()
    .addRule(TaikaiRule.of(ArchbaseNamingRules.adaptersShouldEndWithAdapter()))
    .addRule(TaikaiRule.of(ArchbaseDddRules.entitiesShouldExtendPersistenceBase()))
    .checkAll(true)
    .check();
```

## Limitações

- **Entidades por empresa.** `CompanyPersistenceEntityBase` não estende `PersistenceEntityBase` nem
  `TenantPersistenceEntityBase`; entidades que a estendem violam as regras DDD e de multitenancy.
- `withAggregateRules()` acusa cada `@ManyToOne` para outro agregado em modelos em que a entidade JPA é o próprio
  agregado. Por isso fica fora de `withAllRules()`.
- `ExampleArchitectureTest` (pacote `examples`) está em `src/main` com `@Disabled`; serve só de leitura.
- O módulo `archbase-validation-ddd-model` (`ArchbaseRules`) tem predicados antigos para o modelo de agregados que,
  até a 4.1.1, não selecionam campo nenhum e falham com "failed to check any classes". Use `withAggregateRules()`.

## Boas práticas

| Prática | Descrição |
|---|---|
| Rode no CI | O teste falha e bloqueia o build quando uma regra é violada |
| `checkAll(true)` | Mostra todos os erros de uma vez |
| Comece com `lenient()` | Em projetos em migração; ligue os grupos aos poucos |
| Confira a versão do ArchUnit | 1.4.2; com 1.0.1 nada é examinado |

## Próximos passos

- [archbase-architecture](/docs/modulos/archbase-architecture) — as anotações de estilo
- [Guias: Testes](/docs/guias/testing)
- [Documentação do Taikai](https://enofex.github.io/taikai/)
- [Guia do ArchUnit](https://www.archunit.org/userguide/html/000_Index.html)
