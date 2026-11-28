---
title: archbase-error-handling
sidebar_position: 12
---

# archbase-error-handling

`@ControllerAdvice` que converte toda exceção lançada por um `@RestController` numa resposta JSON padronizada
(`code`, `message`, erros de campo e propriedades extras), com códigos configuráveis por propriedade.

O módulo **não traz exceções de domínio prontas** (não existem `ResourceNotFoundException`,
`BusinessRuleException`, `ConflictException` etc.). Você escreve as suas e define o status com `@ResponseStatus`,
com `ArchbaseRuntimeException` ou com um handler próprio. Veja o [guia de tratamento de erros](/docs/guias/error-handling).

## Instalação

```xml
<dependency>
    <groupId>br.com.archbase</groupId>
    <artifactId>archbase-error-handling</artifactId>
    <version>3.5.0</version>
</dependency>
```

Já chega pelo `archbase-domain-driven-design` (portanto por `archbase-starter-core` e `archbase-starter`) e pelo
`archbase-starter-messaging`. `spring-boot-starter-web` é `provided`: a aplicação precisa ter Spring MVC.

## Auto-configuração

`ArchbaseErrorHandlingConfiguration`, registrada em `AutoConfiguration.imports`. Liga quando a aplicação é web
**servlet** e `archbase.error.handling.enabled` não é `false`. Registra:

| Bean | Tipo | Condição extra |
|---|---|---|
| `errorHandlingControllerAdvice` | `ErrorHandlingControllerAdvice` | — |
| `defaultHandler` | `SimpleFallbackApiExceptionHandler` | sem outro `FallbackApiExceptionHandler` (`@ConditionalOnMissingBean`) |
| `typeMismatchApiExceptionHandler` | `TypeMismatchArchbaseApiExceptionHandler` | — |
| `springValidationApiExceptionHandler` | `SpringValidationArchbaseApiExceptionHandler` | — |
| `beanValidationApiExceptionHandler` | `BeanValidationArchbaseApiExceptionHandler` | `jakarta.validation.ConstraintViolationException` no classpath |
| `springSecurityApiExceptionHandler` | `SpringSecurityArchbaseApiExceptionHandler` | `AccessDeniedException` no classpath |
| `objectOptimisticLockingFailureApiExceptionHandler` | `ObjectOptimisticLockingFailureArchbaseApiExceptionHandler` | `ObjectOptimisticLockingFailureException` no classpath |

A configuração carrega, por `@PropertySource`, o arquivo `error-handling-defaults.properties` com os códigos padrão;
valores do `application.properties` têm precedência.

## Propriedades

| Propriedade | Padrão | Efeito |
|---|---|---|
| `archbase.error.handling.enabled` | `true` | `false` desliga todo o módulo |
| `archbase.error.handling.exception-logging` | `MESSAGE_ONLY` | `NO_LOGGING`, `MESSAGE_ONLY` ou `WITH_STACKTRACE`. Resposta 5xx sai em ERROR (com a pilha só em `WITH_STACKTRACE`); 4xx sai em WARN, com a pilha só em DEBUG |
| `archbase.error.handling.hide-server-error-messages` | `false` | `true` troca a `message` das respostas 5xx do tratamento genérico por `Erro interno do servidor`; o log continua completo |
| `archbase.error.handling.codes.<chave>` | ver abaixo | Troca o `code`. Chave: nome completo da classe da exceção, código da restrição de Bean Validation (`NotNull`) ou `campo.Restrição` (`email.NotBlank`) |
| `archbase.error.handling.messages.<chave>` | — | Troca a `message` de um erro de campo. Chave: `campo.Restrição` ou `Restrição` |

:::warning Produção
Com o padrão `hide-server-error-messages=false`, a `message` de um 500 é o `getMessage()` da exceção: SQL, nomes de
classe e caminhos internos vão para o cliente. Ligue a propriedade em produção.
:::

## Como uma exceção vira resposta

![Fluxo do ErrorHandlingControllerAdvice: handlers em ordem, fallback, log e resposta](/img/error-handling-flow.svg)

`ErrorHandlingControllerAdvice` é `@ControllerAdvice(annotations = RestController.class)` e tem um único
`@ExceptionHandler` para `Throwable`. Para cada exceção:

1. percorre os beans `ArchbaseApiExceptionHandler` ordenados por `@Order`/`Ordered` e usa o primeiro cujo
   `canHandle` devolve `true`;
2. se nenhum aceita, usa o `FallbackApiExceptionHandler`;
3. registra em log conforme `exception-logging` e o status da resposta.

| Handler | Exceções | Status | Extras na resposta |
|---|---|---|---|
| Validação | `MethodArgumentNotValidException` | 400 | `fieldErrors`, `globalErrors` |
| Validação | `HttpMessageNotReadableException` | 400 | — |
| Bean Validation | `ConstraintViolationException`, também quando é a causa (até 10 níveis) de outra exceção, como a `TransactionSystemException` do commit | 400 | `fieldErrors` (o valor recusado só quando é simples: texto, número, booleano, enum, data) |
| Tipo | `TypeMismatchException` e subclasses (`MethodArgumentTypeMismatchException`) | 400 | `property`, `rejectedValue`, `expectedType` |
| Segurança | `AccessDeniedException` e subclasses, como a `AuthorizationDeniedException` da negação de `@HasPermission` (código `ACCESS_DENIED`) | 403 | — |
| Segurança | `AuthenticationCredentialsNotFoundException`, `InsufficientAuthenticationException` | 401 | — |
| Segurança | `AuthenticationServiceException` | 500 | — |
| Segurança | `AccountExpiredException`, `BadCredentialsException`, `UsernameNotFoundException`, `LockedException`, `DisabledException` | 400 | — |
| Lock otimista | `ObjectOptimisticLockingFailureException` | 409 | `identifier`, `persistentClassName` |
| Fallback | qualquer outra | ver abaixo | campos/métodos com `@ArchbaseResponseErrorProperty` |

O handler de segurança aceita as classes da tabela **e as subclasses** delas.

### Status no fallback

`SimpleFallbackApiExceptionHandler` decide o status nesta ordem:

1. o status que a própria exceção traz: `ErrorResponse` do Spring (`ResponseStatusException`,
   `MissingServletRequestParameterException`, `HandlerMethodValidationException`) ou o `getStatusCode()` de uma
   `ArchbaseRuntimeException`;
2. o `@ResponseStatus` da classe **ou de uma superclasse** (é herdado);
3. senão, 500.

Para `ErrorResponse`, a mensagem é o `detail` (sem o prefixo `404 NOT_FOUND`).

### Código e mensagem

- `code`: nome completo da classe da exceção, trocado por `archbase.error.handling.codes.<classe>` se houver. No
  fallback, `@ArchbaseResponseErrorCode("MEU_CODIGO")` na classe tem prioridade sobre o nome da classe (e também pode
  ser trocado por propriedade).
- `message`: `exception.getMessage()`, exceto em `MethodArgumentNotValidException` (texto fixo com o nome do objeto e
  a contagem de erros) e nos 5xx do fallback com `hide-server-error-messages=true`.
- O `code` de uma `ArchbaseRuntimeException` é o nome da classe, **não** o `getCode()` dela. Para um código próprio,
  use `@ArchbaseResponseErrorCode` ou `archbase.error.handling.codes.<classe>`.

Códigos padrão (`error-handling-defaults.properties`): `VALIDATION_FAILED`, `MESSAGE_NOT_READABLE`, `TYPE_MISMATCH`,
`ARGUMENT_TYPE_MISMATCH`, `ACCESS_DENIED`, `ACCOUNT_EXPIRED`, `AUTH_CREDENTIALS_NOT_FOUND`, `AUTH_SERVICE_ERROR`,
`BAD_CREDENTIALS`, `USERNAME_NOT_FOUND`, `INSUFFICIENT_AUTHENTICATION`, `ACCOUNT_LOCKED`, `ACCOUNT_DISABLED`,
`OPTIMISTIC_LOCKING_ERROR` e, para restrições de Bean Validation, `NotNull` → `REQUIRED_NOT_NULL`, `NotBlank` →
`REQUIRED_NOT_BLANK`, `Size` → `INVALID_SIZE`, `Email` → `INVALID_EMAIL`, `Pattern` →
`REGEX_PATTERN_VALIDATION_FAILED`, `Min` → `VALUE_LESS_THAN_MIN`, `Max` → `VALUE_GREATER_THAN_MAX` etc.

## Formato da resposta

`ArchbaseApiErrorResponse` é serializado com `@JsonInclude(NON_EMPTY)`: listas vazias e nulos somem; **o status HTTP
não aparece no corpo** (só no status da resposta); não há `timestamp` nem `path`; propriedades extras ficam no nível
raiz (`@JsonAnyGetter`).

```json
{
  "code": "VALIDATION_FAILED",
  "message": "A validação falhou para o objeto='clienteDto'. Contagem de erros: 1",
  "fieldErrors": [
    { "code": "REQUIRED_NOT_BLANK", "property": "nome", "message": "must not be blank", "rejectedValue": "" }
  ]
}
```

| Classe | Campos |
|---|---|
| `ArchbaseApiErrorResponse` | `code`, `message`, `fieldErrors`, `globalErrors`, propriedades extras (o `httpStatus` não é serializado) |
| `ArchbaseApiFieldError` | `code`, `property`, `message`, `rejectedValue` |
| `ArchbaseApiGlobalError` | `code`, `message` |

## Anotações

### @ArchbaseResponseErrorCode

Na classe da exceção, define o `code` usado pelo fallback.

### @ArchbaseResponseErrorProperty

Em campo ou método da exceção, acrescenta uma propriedade à resposta. Atributos: `value` (nome no JSON; vazio usa o
nome do campo ou da propriedade do getter) e `includeIfNull` (padrão `false`). Em campos, só os declarados na própria
classe da exceção são lidos (não os herdados); em métodos, só os públicos sem parâmetros.

```java
import br.com.archbase.error.annotations.ArchbaseResponseErrorCode;
import br.com.archbase.error.annotations.ArchbaseResponseErrorProperty;
import org.springframework.http.HttpStatus;
import org.springframework.web.bind.annotation.ResponseStatus;

@ResponseStatus(HttpStatus.UNPROCESSABLE_ENTITY)
@ArchbaseResponseErrorCode("ESTOQUE_INSUFICIENTE")
public class EstoqueInsuficienteException extends RuntimeException {

    @ArchbaseResponseErrorProperty
    private final String produtoId;

    @ArchbaseResponseErrorProperty("disponivel")
    private final int quantidadeDisponivel;

    public EstoqueInsuficienteException(String produtoId, int quantidadeDisponivel) {
        super("Estoque insuficiente para o produto " + produtoId);
        this.produtoId = produtoId;
        this.quantidadeDisponivel = quantidadeDisponivel;
    }
}
```

Resposta: status 422 e

```json
{
  "code": "ESTOQUE_INSUFICIENTE",
  "message": "Estoque insuficiente para o produto 42",
  "produtoId": "42",
  "disponivel": 3
}
```

## ArchbaseRuntimeException

`br.com.archbase.error.handling.ArchbaseRuntimeException` resolve a mensagem por um `MessageSource`. Todos os
construtores recebem o `MessageSource`:

| Construtor | Status | Mensagem |
|---|---|---|
| `(MessageSource, String code, String message)` | 500 | `message` |
| `(MessageSource, HttpStatus, String code, String message)` | o informado | `message` |
| `(MessageSource, String code, Object... values)` | nenhum (cai no `@ResponseStatus` ou 500) | `messageSource.getMessage(code, values, Locale.getDefault())` |
| `(MessageSource, HttpStatus, String code, Object... values)` | o informado | idem |

O `Locale` usado é o padrão da JVM, não o da requisição.

## Handler próprio

Declare um bean que implemente `ArchbaseApiExceptionHandler` (`canHandle` + `handle`) ou estenda
`AbstractArchbaseApiExceptionHandler`, que aplica `archbase.error.handling.codes`. Os handlers do módulo não têm
`@Order`; dê `@Order` ao seu para ele ser consultado antes.

```java
import br.com.archbase.error.handling.ArchbaseApiErrorResponse;
import br.com.archbase.error.handling.ArchbaseErrorHandlingProperties;
import br.com.archbase.error.handling.handler.AbstractArchbaseApiExceptionHandler;
import org.springframework.core.annotation.Order;
import org.springframework.dao.DataIntegrityViolationException;
import org.springframework.http.HttpStatus;
import org.springframework.stereotype.Component;

@Component
@Order(0)
public class ConflitoHandler extends AbstractArchbaseApiExceptionHandler {

    public ConflitoHandler(ArchbaseErrorHandlingProperties properties) {
        super(properties);
    }

    @Override
    public boolean canHandle(Throwable exception) {
        return exception instanceof DataIntegrityViolationException;
    }

    @Override
    public ArchbaseApiErrorResponse handle(Throwable exception) {
        return new ArchbaseApiErrorResponse(HttpStatus.CONFLICT, getErrorCode(exception), "Registro em conflito");
    }
}
```

Para trocar o fallback, declare um bean `FallbackApiExceptionHandler`: o `defaultHandler` tem
`@ConditionalOnMissingBean` e deixa de ser criado.

## Limitações

- Só cobre `@RestController`. Exceções em `@Controller` com `@ResponseBody`, em filtros (inclusive os do Spring
  Security, como o 401 de token inválido) e em aplicações reativas não passam por aqui.
- Até a 3.5.0, só o `@ResponseStatus` da própria classe contava (status de `ResponseStatusException`, de
  `ArchbaseRuntimeException` e herdado respondiam 500), todo erro saía em ERROR e a negação de `@HasPermission`
  (`AuthorizationDeniedException`) respondia 500 em vez de 403.

## Próximos passos

- [Guia: tratamento de erros](/docs/guias/error-handling)
- [archbase-validation](/docs/modulos/validation)
