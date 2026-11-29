---
title: archbase-query (RSQL)
sidebar_position: 6
---

# archbase-query

Filtros RSQL para JPA: parser próprio (gerado por JavaCC), conversão de RSQL em `Specification` do Spring Data JPA
ou em `BooleanExpression` do QueryDSL, controle de quais propriedades e operadores o cliente pode usar, proteção de
seletores contra `OR` e limite de tamanho de página. Para o passo a passo, veja [Usando RSQL](/docs/guias/using-rsql).

## Instalação

Chega pelo `archbase-domain-driven-design`, portanto por `archbase-starter-core` e `archbase-starter`. Para declarar
direto:

```xml
<dependency>
    <groupId>br.com.archbase</groupId>
    <artifactId>archbase-query</artifactId>
    <version>4.0.0</version>
</dependency>
```

## Configuração

O módulo em si não tem auto-configuração nem lê propriedades. Toda a configuração é **estática** (mapas globais em
`RSQLCommonSupport`) e só funciona depois que alguém cria um `ArchbaseRSQLJPASupport` com os `EntityManager` da
aplicação; sem isso, a conversão falha com `IllegalStateException`.

O `archbase-starter-core` faz isso (`ArchbaseRSQLConfiguration`):

| Propriedade (lida pelo starter) | Padrão | Efeito |
|---|---|---|
| `archbase.rsql.enabled` | `true` | Cria o bean `ArchbaseRSQLJPASupport` com todos os `EntityManager` do contexto |
| `archbase.rsql.max-page-size` | `1000` | Limite usado por `ArchbasePageableGuard`; `<= 0` desliga |
| `archbase.rsql.strict-path-access-control` | `false` | Confere a lista branca também nos segmentos intermediários do seletor (abaixo) |

O starter chama `RSQLCommonSupport.clear()` quando o contexto fecha. Não existem as propriedades
`archbase.rsql.case-insensitive` nem `archbase.rsql.page.*`.

Sem o starter:

```java
@Bean
ArchbaseRSQLJPASupport rsqlSupport(ApplicationContext ctx) {
    return new ArchbaseRSQLJPASupport(ctx.getBeansOfType(EntityManager.class));
}
```

## Sintaxe

`;` (ou `and`) é E, `,` (ou `or`) é OU; o E tem precedência; parênteses agrupam. Valores com espaço ou caractere
reservado vão entre aspas.

| Operador | Sinônimos | Efeito |
|---|---|---|
| `==` | | Igual. Em `String`, `*` vira curinga (`like`) e `^` torna a comparação insensível a maiúsculas |
| `!=` | | Diferente, com as mesmas regras de `*` e `^` |
| `=gt=`, `=ge=`, `=lt=`, `=le=` | `>`, `>=`, `<`, `<=` | Comparação; só para tipos `Comparable` |
| `=in=`, `=out=` | | Lista: `status=in=(A,B)` |
| `=bt=`, `=nb=` | `=between=`, `=notbetween=` | Exatamente dois valores: `preco=bt=(10,20)` |
| `=na=`, `=nn=` | `=isnull=`/`=null=`, `=notnull=`/`=isnotnull=` | Nulo / não nulo (o valor é ignorado, mas obrigatório) |
| `=ke=`, `=nk=` | `=like=`, `=notlike=` | `like '%valor%'` |
| `=ic=` | `=icase=` | Igual, sem diferenciar maiúsculas |
| `=ik=`, `=ni=` | `=ilike=`, `=inotlike=` | `like` sem diferenciar maiúsculas |

Seletores aceitam caminho com ponto (`categoria.nome`): associações viram `LEFT JOIN` (um-para-um e um-para-muitos)
ou `JOIN` (as demais, como muitos-para-um); `@Embedded` e `@ElementCollection` também são percorridos. O seletor precisa terminar num atributo básico.

Valores são convertidos para o tipo do atributo: primeiro pelo `ConversionService` do módulo, depois por regras
próprias (`UUID`, `LocalDate`, `LocalDateTime`, `OffsetDateTime`, `ZonedDateTime`, `Date` no formato ISO, booleano
`true`/`false`/`1`/`0`, enum pelo nome, ou construtor `(String)`). Valor que não converte vira `null`; em `==`/`!=`
sobre tipo não `String`, a condição vira falsa (e é registrado WARN).

## API

### Specification

```java
import br.com.archbase.query.rsql.jpa.ArchbaseRSQLJPASupport;

Specification<Cliente> spec = ArchbaseRSQLJPASupport.toSpecification("nome==Ana*;idade>18");
Page<Cliente> pagina = repository.findAll(spec, pageable);
```

| Método estático de `ArchbaseRSQLJPASupport` | Observação |
|---|---|
| `toSpecification(rsql)` / `rsql(rsql)` | Sinônimos, com as mesmas sobrecargas |
| `toSpecification(rsql, distinct)` | Aplica `query.distinct(distinct)` |
| `toSpecification(rsql, Map<String,String> propertyPathMapper)` | Seletor público → caminho JPA, só para esta consulta |
| `toSpecification(rsql, List<RSQLCustomPredicate<?>>)` | Operadores próprios (abaixo) |
| `toSort(sort)`, `toSort(sort, propertyPathMapper)` | Devolve uma `Specification` que acrescenta `ORDER BY`; ver [Ordenação](#ordenação) |
| `findAll`, `findOne`, `count` (recebem `JpaSpecificationExecutor` e a string RSQL) | Atalhos sem tipo genérico (`List`, `Page`, `Optional` crus) |

String vazia ou `null` gera `Specification` sem filtro. Erro de sintaxe lança `RSQLParserException`
(`br.com.archbase.query.rsql.parser`); propriedade desconhecida, operador inválido para o tipo ou acesso negado lançam
`IllegalArgumentException`.

`RSQLCommonSupport.toMultiValueMap(rsql)` e `toComplexMultiValueMap(rsql)` analisam a string sem consultar o banco e
devolvem seletor → valores (o segundo, seletor → operador → valores), ignorando a estrutura E/OU.

### QueryDSL

```java
import br.com.archbase.query.rsql.querydsl.ArchbaseRSQLQueryDslSupport;

BooleanExpression filtro = ArchbaseRSQLQueryDslSupport.toPredicate("nome==Ana", QCliente.cliente);
List<Cliente> lista = repository.findAll(filtro);
```

Também aceita `propertyPathMapper`. O caminho QueryDSL aplica as mesmas listas, os mesmos mapeamentos e a mesma
proteção de seletores do caminho JPA. As classes `Q*` são geradas pela aplicação.

### Operador próprio

```java
import br.com.archbase.query.rsql.common.RSQLCustomPredicate;
import br.com.archbase.query.rsql.parser.ast.ComparisonOperator;

RSQLCustomPredicate<String> naoVazio = new RSQLCustomPredicate<>(
        new ComparisonOperator("=naovazio="), String.class,
        in -> in.getCriteriaBuilder().notEqual(in.getPath(), ""));
List<RSQLCustomPredicate<?>> custom = List.of(naoVazio);

Specification<Cliente> spec = ArchbaseRSQLJPASupport.toSpecification("email=naovazio=x", custom);
```

O símbolo precisa casar com `=[a-zA-Z]*=`. Os argumentos chegam convertidos para o tipo informado.

## Controle de acesso

Métodos estáticos de `RSQLCommonSupport` (herdados por `ArchbaseRSQLJPASupport`), em geral chamados uma vez na
inicialização:

| Método | Efeito |
|---|---|
| `addMapping(Entidade.class, "seletor", "propriedade")` / `addMapping(Entidade.class, Map)` | Apelido de propriedade por entidade, aplicado em todas as consultas |
| `addPropertyWhitelist(Entidade.class, "prop")` / `(…, List)` | Com lista definida, só essas propriedades da entidade podem ser filtradas |
| `addPropertyBlacklist(Entidade.class, "prop")` / `(…, List)` | Propriedades proibidas |
| `addOperatorWhitelist(Entidade.class, "prop", ops...)` | Com lista definida, só esses operadores na propriedade |
| `addOperatorBlacklist(Entidade.class, "prop", ops...)` | Operadores proibidos na propriedade (ex.: `RSQLOperators.LIKE`) |
| `addProtectedSelector(Entidade.class, "sel"...)` | O seletor não pode aparecer dentro de um `OR` |
| `addConverter(Tipo.class, Converter<String, Tipo>)`, `addEntityAttributeParser(Tipo.class, Function)` | Conversão de valor para um tipo |
| `addEntityAttributeTypeMap(Tipo.class, OutroTipo.class)` | Trata atributos de `Tipo` como `OutroTipo` na conversão |
| `setMaxPageSize(int)` | Limite usado por `ArchbasePageableGuard` |
| `setStrictPathAccessControl(boolean)` | O mesmo que `archbase.rsql.strict-path-access-control` |
| `clear()` | Apaga mapeamentos, listas, seletores protegidos e o cache de metamodelo, e desliga o modo estrito (não apaga conversores nem o limite de página) |

`RSQLOperators` (`br.com.archbase.query.rsql.common`) tem as constantes dos operadores: `EQUAL`, `NOT_EQUAL`,
`GREATER_THAN`, `LIKE`, `IGNORE_CASE_LIKE`, `IN`, `BETWEEN` etc.

![Caminho de uma consulta RSQL até a Specification](/img/rsql-access-control.svg)

### Listas por segmento

Cada segmento do seletor é conferido contra a classe que o declara. Em `categoria.nome` sobre `Produto`:

- `nome` é conferido nas listas branca e negra de `Categoria`, e nas listas de operador;
- `categoria` é conferido na **lista negra** de `Produto`, sempre: com `categoria` nela, nenhum caminho que passe por
  ela é aceito;
- `categoria` só é conferido na **lista branca** de `Produto` com `archbase.rsql.strict-path-access-control=true`.
  No padrão, uma lista branca só na raiz não impede filtrar pelos atributos das associadas; quem lista em cada classe
  só os campos dela continua funcionando.

Um seletor que termina numa associação (`categoria==1`) é recusado com `IllegalArgumentException`.

### Seletores protegidos

`RSQLOrBypassAnalyzer` rejeita (`IllegalArgumentException`) uma consulta em que um seletor protegido aparece sob um
`OR`, para que `donoId==X;nome==a,nome==b` — lido como `(donoId==X;nome==a),nome==b` — não escape da condição.
Vale nos caminhos JPA e QueryDSL. Sem seletor registrado para a entidade, não faz nada. A verificação usa o seletor
como escrito na consulta, antes de qualquer mapeamento.

O isolamento por tenant do Archbase não depende disso: é feito pelo `@TenantId` do Hibernate (veja
[archbase-multitenancy](/docs/modulos/multitenancy)).

## Ordenação

`toSort("campo1:asc;campo2,desc;assoc.campo3")`: itens separados por `;`, direção depois de `:` ou `,`, ASC quando
omitida — `"nome"`, `"nome:asc"` e `"nome,asc"` são equivalentes. Combine com o filtro:

```java
Specification<Produto> spec = ArchbaseRSQLJPASupport.<Produto>toSpecification(filter)
        .and(ArchbaseRSQLJPASupport.toSort(sort));
Page<Produto> pagina = repository.findAll(spec, PageRequest.of(page, size));
```

A ordenação passa pela **lista negra** (em cada segmento) e pelo `propertyPathMapper`, mas não pela lista branca
nem por `addMapping`.

## Tamanho de página

`ArchbasePageableGuard.guard(pageable)` devolve um `PageRequest` com o tamanho reduzido ao máximo (e registra WARN)
quando o pedido excede `RSQLCommonSupport.getMaxPageSize()`; `clampSize(int)` faz o mesmo com um número. Não recusa a
requisição. Os controllers genéricos do `archbase-domain-driven-design` chamam `clampSize`; consultas que a aplicação
monta por conta própria precisam chamar o guard.

## Integração com `rsql-jpa-search`

O módulo `archbase-query-contract` liga a biblioteca `rsql-jpa-search` (contrato de busca: campos expostos, seletor
público → caminho JPA, operadores permitidos) ao motor do Archbase: a `Specification` final é gerada por
`ArchbaseRSQLJPASupport`. Nenhum starter o traz; declare-o e veja o README do módulo no repositório do framework.
A auto-configuração registra o bean `archbaseRsqlBackendAdapter` com `archbase.query.contract.enabled` (padrão
`true`); as listas e seletores protegidos de `RSQLCommonSupport` continuam valendo, somados às regras da definição.

## Limitações

- **Estado global por JVM.** Mapeamentos, listas e conversores são estáticos: valem para todos os contextos Spring
  da JVM e persistem entre testes até `clear()`.
- `=ke=` e afins não escapam `%` e `_` do valor: o cliente pode usá-los como curinga.
- A busca JSON de `findAll(String filter, Pageable)` do repositório Archbase (`{"search", "fields"}`) **não** passa
  por estas listas.
- **Row-level security não está implementado.** O pacote `br.com.archbase.query.rls.support` tem `@DynamicFilter`,
  `RowLevelSecurityFilter` e `ArchbaseRowLevelSecurityFilterEntityLocator`, mas nada os registra nem os chama.
  Anotar uma entidade com `@DynamicFilter` não filtra nada.
- O parser é do próprio Archbase; ele não usa a biblioteca `rsql-jpa-specification` (PerplexHub).

## Solução de problemas

| Sintoma | Causa |
|---|---|
| `RSQLParserException` | Sintaxe: `nome=Ana` (falta `==`), aspas não fechadas, operador desconhecido |
| `IllegalArgumentException: Propriedade desconhecida: nomme` | O seletor não existe na entidade (ou o mapeamento aponta para nome errado) |
| `IllegalArgumentException: ... está na lista negra` / `... não está na lista de permissões` | Lista negra ou branca |
| `IllegalArgumentException: Seletor categoria não termina num atributo comparável` | Seletor termina em associação ou embutido |
| `IllegalStateException` ao aplicar a `Specification` | `ArchbaseRSQLJPASupport` não foi criado (sem o starter ou com `archbase.rsql.enabled=false`) |
| Filtro com `==` em número não traz nada | Valor não converteu para o tipo (veja o WARN no log) |

## Próximos passos

- [Usando RSQL](/docs/guias/using-rsql)
- [Criando Repositories](/docs/guias/creating-repositories)
