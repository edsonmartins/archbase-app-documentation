---
title: archbase-validation
sidebar_position: 7
---

# archbase-validation

Duas coisas num módulo só:

| Parte | Pacote | Para quê |
|---|---|---|
| **Validador fluente** | `br.com.archbase.validation.fluentvalidator` | Regras programáticas de domínio (`AbstractArchbaseValidator`), usadas no `validate()` das entidades |
| **Restrições Bean Validation** | `br.com.archbase.validation.constraints` | Anotações extras para DTOs e entidades (`@CPF`, `@CNPJ`, `@IE`, `@FieldMatch`...) |

É biblioteca: não há auto-configuração nem propriedades no módulo.

## Instalação

```xml
<dependency>
    <groupId>br.com.archbase</groupId>
    <artifactId>archbase-validation</artifactId>
    <version>4.1.0</version>
</dependency>
```

Traz `jakarta.validation-api`, `hibernate-validator`, `archbase-shared-kernel`, `caelum-stella` (CPF/CNPJ), `jsoup`
(para `@SafeHtml`) e `aspectjweaver`.

## Validador fluente

### Contratos

`DomainEntityBase` e `DomainAggregatorBase` (em `archbase-domain-driven-design-spec`) declaram
`public abstract ValidationResult validate()`, com o tipo `br.com.archbase.ddd.domain.contracts.ValidationResult`:

| Tipo | Membros |
|---|---|
| `ValidationResult` (interface) | `boolean isValid()`, `Collection<ValidationError> getErrors()` |
| `ValidationError` | `getField()`, `getMessage()`, `getCode()`, `getAttemptedValue()` (só valores simples; objetos viram `null`) |
| `ArchbaseValidationResult` (implementação, no `fluentvalidator.context`) | `ok()`, `fail(Collection<ValidationError>)`, `isInvalidThrow(Class)` |

### Escrevendo um validador

```java
import br.com.archbase.validation.fluentvalidator.AbstractArchbaseValidator;

import java.math.BigDecimal;

import static br.com.archbase.validation.fluentvalidator.predicate.CollectionPredicate.empty;
import static br.com.archbase.validation.fluentvalidator.predicate.ComparablePredicate.greaterThan;
import static br.com.archbase.validation.fluentvalidator.predicate.LogicalPredicate.not;
import static br.com.archbase.validation.fluentvalidator.predicate.ObjectPredicate.nullValue;
import static br.com.archbase.validation.fluentvalidator.predicate.StringPredicate.stringEmptyOrNull;
import static br.com.archbase.validation.fluentvalidator.predicate.StringPredicate.stringSizeBetween;

public class PedidoValidator extends AbstractArchbaseValidator<Pedido> {

    @Override
    public void rules() {
        ruleFor(Pedido::getClienteId)
                .must(not(stringEmptyOrNull()))
                    .withMessage("Cliente é obrigatório")
                    .withFieldName("clienteId")
                    .critical();

        ruleFor(Pedido::getObservacao)
                .must(stringSizeBetween(0, 500))
                    .when(not(nullValue()))
                    .withMessage("Observação tem no máximo 500 caracteres")
                    .withFieldName("observacao");

        ruleFor(Pedido::getTotal)
                .must(greaterThan(BigDecimal.ZERO))
                    .when(not(nullValue()))
                    .withMessage("Total deve ser positivo")
                    .withCode("TOTAL_INVALIDO")
                    .withFieldName("total");

        ruleForEach(Pedido::getItens)
                .must(not(empty()))
                    .when(not(nullValue()))
                    .withMessage("Pedido deve ter ao menos um item")
                    .withFieldName("itens")
                .whenever(not(nullValue()))
                    .withValidator(new ItemPedidoValidator());
    }
}
```

`rules()` é **público** (declarado em `ArchbaseValidator`): `protected void rules()`, como aparece em exemplos antigos,
não compila.

Na entidade de domínio, `validate()` delega ao validador — é o padrão das entidades do próprio framework
(`Group`, `Profile`, `Resource` em `archbase-security`):

```java
@Override
public ArchbaseValidationResult validate() {
    return new PedidoValidator().validate(this);
}
```

### Métodos

| Método | Efeito |
|---|---|
| `ruleFor(Function)` / `ruleFor(String campo, Function)` | Regras para uma propriedade |
| `ruleForEach(Function)` | Regras para uma coleção (o `must` recebe a coleção; `withValidator` valida cada item) |
| `.must(Predicate)` | A condição que precisa ser verdadeira |
| `.when(Predicate)` | Só avalia o `must` anterior se a condição valer |
| `.whenever(Predicate)` + `.withValidator(v)` | Aplica outro validador ao valor quando a condição valer |
| `.withMessage(String \| Function)`, `.withFieldName(...)`, `.withCode(...)`, `.withAttempedValue(...)` | Dados do `ValidationError` gerado (o nome é `withAttempedValue`, sem o "t") |
| `.critical()` | Marca a regra como crítica: com `failFastRule()`, a validação para na primeira crítica que falhar |
| `.critical(Classe.class)` | Falhando, lança a exceção informada (subclasse de `fluentvalidator.exception.ArchbaseValidationException` com construtor `(ArchbaseValidationResult)`) |
| `.handlerInvalidField(...)` | Monta os `ValidationError` por conta própria |
| `failFastRule()` | No validador: para na primeira regra crítica que falhar. Sem ele, todas as regras são avaliadas |
| `setPropertyOnContext` / `getPropertyOnContext` | Expõe o objeto validado a validadores aninhados (contexto por thread) |
| `validate(T)`, `validate(Collection<T>)`, `validate(T, ValidationResultTransform)` | Executam a validação |

### Predicados

Todos em `br.com.archbase.validation.fluentvalidator.predicate`, como métodos estáticos:

| Classe | Exemplos |
|---|---|
| `StringPredicate` | `stringEmptyOrNull`, `stringContains`, `stringEquals`, `stringEqualsIgnoreCase`, `stringMatches`, `stringSize`, `stringSizeBetween`, `stringSizeGreaterThan`, `stringInCollection`, `isNumeric`, `isNumber`, `isAlpha`, `isAlphaNumeric`, `isDate`, `isDateTime`, `isTime`, `isUUID` |
| `ComparablePredicate` | `equalTo`, `greaterThan`, `greaterThanOrEqual`, `lessThan`, `lessThanOrEqual`, `between`, `betweenInclusive` |
| `ObjectPredicate` | `nullValue`, `equalObject`, `instanceOf` |
| `LogicalPredicate` | `not`, `isTrue`, `isFalse` |
| `CollectionPredicate` | `empty`, `hasItem`, `hasItems`, `hasAny`, `hasSize`, `hasSizeBetween`, `hasSizeBetweenInclusive` |
| `MapPredicate`, `DatePredicate`, `DateTimePredicate`, `LocalDatePredicate`, `LocalDateTimePredicate`, `LocalTimePredicate`, `TimePredicate` | comparações por tipo |

Muitos têm sobrecarga com `Function<T, ...>` para comparar campos do mesmo objeto. Não existem `isNotBlank`,
`isGreaterThan`, `isBetween`, `lengthBetween` nem `Validator.of(...).require(...)`.

### Do resultado à resposta HTTP

O resultado não vira resposta sozinho. Lance uma exceção sua com `@ResponseStatus` — veja
[Tratamento de erros](/docs/guias/error-handling) (seção "Validação de domínio"). As duas
`ArchbaseValidationException` do módulo (`br.com.archbase.validation.exception` e
`br.com.archbase.validation.fluentvalidator.exception`, esta abstrata) **não** têm `@ResponseStatus` nem handler no
`archbase-error-handling`: lançadas como estão, respondem 500.

## Restrições Bean Validation

Anotações em `br.com.archbase.validation.constraints`, usadas como qualquer restrição Jakarta:

| Grupo | Anotações |
|---|---|
| Documentos brasileiros | `@CPF`, `@CNPJ`, `@IE`, `@NIT`, `@TituloEleitoral` |
| Texto | `@Alpha`, `@AlphaSpace`, `@Alphanumeric`, `@AlphanumericSpace`, `@AsciiPrintable`, `@UpperCase`, `@LowerCase`, `@StartsWith`, `@EndsWith`, `@Length`, `@Numeric`, `@Password`, `@SafeHtml` |
| Formato | `@Email`, `@URL`, `@UUID`, `@IPv4`, `@IPv6`, `@Domain`, `@IsDate`, `@Parseable`, `@EAN`, `@CreditCardNumber`, `@LuhnCheck`, `@Mod10Check`, `@Mod11Check`, `@ModCheck` |
| Valores | `@GreaterThan`, `@GreaterOrEqualsThan`, `@LessThan`, `@LessOrEqualsThan`, `@Range`, `@OneOfStrings`, `@OneOfIntegers`, `@OneOfLongs`, `@OneOfDoubles`, `@OneOfChars`, `@InstanceOf`, `@NotInstanceOf`, `@Before`, `@After` |
| Entre campos (na classe) | `@FieldMatch`, `@EqualsFields`, `@FromDateBeforeOrSameAsToDate`, `@FromDatetimeBeforeOrSameAsToDatetime`, `@NotNullIfAnotherFieldHasValue`, `@NullIfAnotherFieldHasValue` |
| Outras | `@Required`, `@NotBlank`, `@NotEmpty`, `@JsAssert`, `@ConstraintComposition` |

```java
import br.com.archbase.validation.constraints.CNPJ;
import br.com.archbase.validation.constraints.CPF;

public record NovoClienteDto(
        @jakarta.validation.constraints.NotBlank String nome,
        @CPF String cpf,
        @CNPJ(formatted = true) String cnpj) {
}
```

As mensagens padrão estão em `ValidationMessages.properties` / `ValidationMessages_ptBR.properties` do módulo
(chaves `br.com.archbase.bean.validation.constraints.<Anotação>.message`). Com `archbase-starter-core`, a aplicação
ganha um bean `validator` (Hibernate Validator com `ArchbaseMessageInterpolator`) se não declarar um
`jakarta.validation.Validator` próprio.

Falha de Bean Validation em `@Valid @RequestBody` responde 400 (`MethodArgumentNotValidException`), e
`ConstraintViolationException` também responde 400 — ver [archbase-error-handling](/docs/modulos/error-handling).

## BusinessRuleValidator (shared-kernel)

`br.com.archbase.shared.ddd.validation.BusinessRuleValidator`, do `archbase-shared-kernel`, é um acumulador simples
de regras com mensagens em texto:

```java
import br.com.archbase.shared.ddd.validation.BusinessRuleValidator;
import br.com.archbase.shared.ddd.validation.ValidationResult;

ValidationResult resultado = BusinessRuleValidator.create()
        .rule(!pedido.getItens().isEmpty(), "Pedido deve ter ao menos um item")
        .rule(() -> pedido.getTotal().compareTo(new BigDecimal("50")) >= 0, "Valor mínimo é R$ 50,00")
        .validate();

// ou: .validateOrThrow() lança BusinessRuleValidator.ValidationException
```

Atenção: este `ValidationResult` é **outra classe** (`br.com.archbase.shared.ddd.validation.ValidationResult`, erros
como `List<String>`, com `combine(...)`), não o contrato `br.com.archbase.ddd.domain.contracts.ValidationResult` que
`validate()` das entidades devolve. Não existe anotação `@ValidBusinessRules`.

## archbase-validation-ddd-model

Módulo separado com regras ArchUnit (`ArchbaseRules`) para o modelo de domínio. **Não use**: até a 4.1.0 os predicados ainda
não selecionam campo nenhum, e a regra falha sempre com "failed to check any classes" (ou passa sem examinar nada, se
`failOnEmptyShould` estiver desligado). As regras equivalentes que funcionam são `ArchbaseAggregateRules` e
`ArchbaseDddRules`, do [archbase-architecture-rules](/docs/modulos/architecture-rules).

## Próximos passos

- [Tratamento de erros](/docs/guias/error-handling)
- [archbase-error-handling](/docs/modulos/error-handling)
- [archbase-domain-driven-design](/docs/modulos/domain-driven-design)
