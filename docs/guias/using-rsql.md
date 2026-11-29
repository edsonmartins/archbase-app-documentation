---
title: Usando RSQL
sidebar_position: 4
---

# Usando RSQL

RSQL (RESTful Service Query Language) deixa o cliente mandar um filtro em texto, como
`status==ATIVO;preco=lt=100`, que o Archbase converte numa `Specification` do Spring Data JPA. Este guia mostra o
caminho do endpoint até a consulta e, principalmente, como limitar o que o cliente pode filtrar. A referência
completa está em [archbase-query](/docs/modulos/query-rsql).

## Pré-requisitos

Com o `archbase-starter-core` (ou o `archbase-starter`), nada a fazer: o starter cria o `ArchbaseRSQLJPASupport` com
os `EntityManager` do contexto (`archbase.rsql.enabled=true`, padrão). Sem ele, a conversão falha com
`IllegalStateException`. O repositório precisa expor `JpaSpecificationExecutor`, o que
`ArchbaseCommonJpaRepository` já faz.

## Sintaxe em uma tabela

| Escrita | Significado |
|---|---|
| `status==ATIVO` | igual |
| `status!=CANCELADO` | diferente |
| `preco=gt=100` ou `preco>100` | maior (também `=ge=`/`>=`, `=lt=`/`<`, `=le=`/`<=`) |
| `status=in=(NOVO,EM_ANALISE)` / `status=out=(CANCELADO)` | na lista / fora da lista |
| `preco=bt=(10,20)` / `preco=nb=(10,20)` | entre / fora do intervalo (exatamente dois valores) |
| `email=na=x` / `email=nn=x` | nulo / não nulo (o valor é ignorado, mas obrigatório) |
| `nome==Jo*` | em `String`, `*` vira curinga do `like` |
| `nome==^joão` | `^` torna a igualdade insensível a maiúsculas |
| `nome=ke=geladeira` / `nome=ik=geladeira` | contém (`like '%valor%'`) / contém sem diferenciar maiúsculas |
| `a==1;b==2` e `a==1,b==2` | `;` é E, `,` é OU; E tem precedência; parênteses agrupam |
| `categoria.nome==Livros` | caminho com ponto pela associação (vira `JOIN` na consulta) |
| `nome=="Ana Maria"` | valor com espaço ou caractere reservado vai entre aspas |

Datas vão em ISO (`dataCriacao=ge=2026-01-01`, `criadoEm=lt=2026-01-01T00:00:00`). Enum pelo nome, booleano como
`true`/`false`/`1`/`0`, `UUID` como texto.

## Endpoint

```java
import br.com.archbase.query.rsql.jpa.ArchbasePageableGuard;
import br.com.archbase.query.rsql.jpa.ArchbaseRSQLJPASupport;
import org.springframework.data.domain.Page;
import org.springframework.data.domain.PageRequest;
import org.springframework.data.jpa.domain.Specification;

@RestController
@RequestMapping("/api/v1/produtos")
public class ProdutoController {

    private final ProdutoRepository repository;
    private final ProdutoMapper mapper;

    public ProdutoController(ProdutoRepository repository, ProdutoMapper mapper) {
        this.repository = repository;
        this.mapper = mapper;
    }

    @GetMapping
    @HasPermission(action = "VIEW", resource = "PRODUTO", description = "Consultar produtos")
    public Page<ProdutoDto> buscar(@RequestParam(required = false) String filter,
                                   @RequestParam(required = false) String sort,
                                   @RequestParam(defaultValue = "0") int page,
                                   @RequestParam(defaultValue = "20") int size) {

        Specification<Produto> spec = ArchbaseRSQLJPASupport.<Produto>toSpecification(filter)
                .and(ArchbaseRSQLJPASupport.toSort(sort));

        PageRequest pagina = PageRequest.of(page, ArchbasePageableGuard.clampSize(size));
        return repository.findAll(spec, pagina).map(mapper::toDto);
    }
}
```

- `filter` vazio ou nulo gera uma `Specification` sem filtro.
- `toSort` devolve uma `Specification` que acrescenta o `ORDER BY`. Aceita itens separados por `;`, com a direção
  depois de `:` ou `,` e ASC quando omitida: `nome`, `nome:asc`, `preco,desc`, `categoria.nome:asc;preco,desc`.
- `ArchbasePageableGuard.clampSize` reduz o tamanho ao máximo de `archbase.rsql.max-page-size` (padrão 1000; `<= 0`
  desliga). Não recusa a requisição, só reduz.

```bash
GET /api/v1/produtos?filter=status==ATIVO;preco=lt=100&sort=preco,desc&page=0&size=20
GET /api/v1/produtos?filter=categoria.nome==Livros,categoria.nome==Revistas
GET /api/v1/produtos?filter=nome=ik=geladeira;estoque=gt=0
```

Codifique o filtro na URL (`encodeURIComponent` no cliente): valores com `&`, `#`, `+` ou espaço quebram a query
string.

## Restringir o que o cliente pode filtrar

**Sem configuração, o cliente filtra por qualquer atributo mapeado**, inclusive pelos das entidades associadas
(`cliente.cpf`, `usuario.senha`...). Restrinja com as listas de `RSQLCommonSupport`, uma vez na inicialização:

```java
import br.com.archbase.query.rsql.common.RSQLCommonSupport;
import br.com.archbase.query.rsql.common.RSQLOperators;
import jakarta.annotation.PostConstruct;

import java.util.List;

@Configuration
public class RegrasRsql {

    @PostConstruct
    void registrar() {
        // Só estes atributos de Produto podem aparecer num filtro
        RSQLCommonSupport.addPropertyWhitelist(Produto.class, List.of("nome", "preco", "status", "categoria"));
        // E, dentro de categoria, só o nome
        RSQLCommonSupport.addPropertyWhitelist(Categoria.class, List.of("nome"));
        // Nunca por custo, nem por nada que passe por fornecedor
        RSQLCommonSupport.addPropertyBlacklist(Produto.class, List.of("custo", "fornecedor"));
        // like em nome não (vira like '%x%', sem índice)
        RSQLCommonSupport.addOperatorBlacklist(Produto.class, "nome", RSQLOperators.LIKE, RSQLOperators.IGNORE_CASE_LIKE);
    }
}
```

![Caminho de uma consulta RSQL até a Specification](/img/rsql-access-control.svg)

Como as listas são conferidas num seletor com caminho, como `categoria.nome` em `Produto`:

- `nome` (o último segmento) é conferido nas listas de `Categoria`, a classe que o declara.
- `categoria` (segmento intermediário) é conferido na **lista negra** de `Produto` sempre: com `fornecedor` na lista
  negra, `fornecedor.cnpj` é recusado.
- `categoria` só é conferido na **lista branca** de `Produto` com `archbase.rsql.strict-path-access-control=true`.
  No padrão (`false`), uma lista branca só em `Produto` **não impede** `fornecedor.cnpj` se `Fornecedor` não tiver
  lista própria. Para fechar: ligue o modo estrito ou declare a lista branca de cada entidade alcançável.
- Um seletor que termina numa associação (`categoria==1`) é recusado.

Recusa por lista, propriedade desconhecida ou operador proibido lança `IllegalArgumentException`; erro de sintaxe,
`RSQLParserException`. O `archbase-error-handling` não tem tratamento específico para elas: mapeie para 400 no seu
`@ControllerAdvice`, senão o cliente recebe erro de servidor.

`toSort` passa pela lista negra (em cada segmento) e pelo `propertyPathMapper`, mas **não** pela lista branca nem por
`addMapping`.

## Nomes públicos diferentes dos atributos

Para não expor o nome interno do atributo, mapeie um seletor público para o caminho JPA.

Para todas as consultas da entidade:

```java
RSQLCommonSupport.addMapping(Produto.class, "categoria", "categoria.nome");
// filter=categoria==Livros  →  categoria.nome = 'Livros'
```

Só para uma chamada:

```java
Map<String, String> publico = Map.of("cat", "categoria.nome", "valor", "preco");
Specification<Produto> spec = ArchbaseRSQLJPASupport.toSpecification(filter, publico);
```

## Seletores protegidos contra `OR`

Se o endpoint **acrescenta** uma condição obrigatória ao filtro do cliente concatenando texto
(`"donoId==" + usuario + ";" + filter`), um `OR` no filtro escapa dela: `donoId==1;nome==a,nome==b` é lido como
`(donoId==1;nome==a),nome==b`. Registre o seletor como protegido:

```java
RSQLCommonSupport.addProtectedSelector(Documento.class, "donoId");
```

Uma consulta em que `donoId` aparece sob um `OR` é recusada com `IllegalArgumentException`. Melhor ainda é não
concatenar: combine a condição obrigatória como `Specification` separada
(`ArchbaseRSQLJPASupport.toSpecification(filter).and(doDono(usuario))`).

O isolamento por **tenant** não depende disso: o `@TenantId` do Hibernate é aplicado à consulta independentemente do
filtro.

## Testando

```java
@SpringBootTest
class ProdutoRsqlTest {

    @Autowired
    ProdutoRepository repository;

    @Test
    void filtraPorPreco() {
        Specification<Produto> spec = ArchbaseRSQLJPASupport.toSpecification("preco=ge=100;preco=le=1000");

        List<Produto> produtos = repository.findAll(spec);

        assertThat(produtos).allMatch(p ->
                p.getPreco().compareTo(BigDecimal.valueOf(100)) >= 0
                        && p.getPreco().compareTo(BigDecimal.valueOf(1000)) <= 0);
    }

    @Test
    void recusaAtributoForaDaLista() {
        Throwable erro = catchThrowable(() -> repository.findAll(ArchbaseRSQLJPASupport.toSpecification("custo>0")));

        // o Spring pode embrulhar a exceção (InvalidDataAccessApiUsageException)
        assertThat(NestedExceptionUtils.getMostSpecificCause(erro)).isInstanceOf(IllegalArgumentException.class);
    }
}
```

As listas são **estáticas, por JVM**: valem para todos os contextos Spring do processo e persistem entre testes até
`RSQLCommonSupport.clear()` (o starter chama `clear()` quando o contexto fecha, o que também volta o modo estrito para
`false`). Em testes que registram listas, limpe-as no `@AfterEach`.

## Boas práticas

| Prática | Por quê |
|---|---|
| Lista branca para cada entidade alcançável, ou modo estrito | Sem lista, qualquer atributo, inclusive de associadas, pode ser filtrado |
| `addOperatorBlacklist` para `like` em colunas grandes | `=ke=` vira `like '%x%'`, que não usa índice; `%` e `_` do valor também viram curinga |
| `ArchbasePageableGuard` em controllers próprios | Os genéricos do Archbase já aplicam; os seus, não |
| Condição obrigatória como `Specification` à parte | Concatenar texto abre espaço para fuga por `OR` |
| `@HasPermission` no método do endpoint | O RSQL decide o filtro, não quem pode consultar |

## Próximos passos

- [archbase-query (RSQL)](/docs/modulos/query-rsql)
- [Criando Repositories](/docs/guias/creating-repositories)
