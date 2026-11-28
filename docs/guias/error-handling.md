---
title: Tratamento de Erros
sidebar_position: 5
---

# Tratamento de Erros

Com `archbase-starter-core` (ou `archbase-starter`) numa aplicação Spring MVC, o módulo
[archbase-error-handling](/docs/modulos/error-handling) já está ativo: toda exceção que sai de um `@RestController`
vira um JSON com `code` e `message`, e o status HTTP sai da própria exceção. Você **não** precisa escrever um
`@RestControllerAdvice` global — escrever um faz as duas soluções competirem pela mesma exceção.

Este guia mostra os padrões de uso. A referência completa (handlers, propriedades, códigos padrão) está na página do
módulo.

:::info O framework não traz exceções de domínio
Não existem `ResourceNotFoundException`, `BusinessRuleException`, `ConflictException` ou afins no Archbase. Crie as
exceções do seu domínio; o módulo só decide como cada uma vira resposta.
:::

## 1. Exceções de domínio com status

O jeito mais simples: uma hierarquia própria com `@ResponseStatus`. A anotação é **herdada** — vale para as
subclasses.

```java
import br.com.archbase.error.annotations.ArchbaseResponseErrorCode;
import br.com.archbase.error.annotations.ArchbaseResponseErrorProperty;
import org.springframework.http.HttpStatus;
import org.springframework.web.bind.annotation.ResponseStatus;

@ResponseStatus(HttpStatus.NOT_FOUND)
public class RecursoNaoEncontradoException extends RuntimeException {
    public RecursoNaoEncontradoException(String mensagem) {
        super(mensagem);
    }
}

@ResponseStatus(HttpStatus.UNPROCESSABLE_ENTITY)
public class RegraDeNegocioException extends RuntimeException {
    public RegraDeNegocioException(String mensagem) {
        super(mensagem);
    }
}

// herda o 422 da superclasse
@ArchbaseResponseErrorCode("CAIXA_ABERTO")
public class CaixaAbertoException extends RegraDeNegocioException {

    @ArchbaseResponseErrorProperty
    private final String caixaId;

    public CaixaAbertoException(String caixaId) {
        super("Caixa " + caixaId + " ainda está aberto");
        this.caixaId = caixaId;
    }
}
```

```java
@Service
public class CaixaService {

    public void fechar(String caixaId) {
        Caixa caixa = repository.findById(caixaId)
                .orElseThrow(() -> new RecursoNaoEncontradoException("Caixa não encontrado: " + caixaId));
        if (!caixa.podeSerFechado()) {
            throw new CaixaAbertoException(caixaId);
        }
        // ...
    }
}
```

Respostas:

```text
404  {"code":"com.exemplo.dominio.RecursoNaoEncontradoException","message":"Caixa não encontrado: 7"}
422  {"code":"CAIXA_ABERTO","message":"Caixa 7 ainda está aberto","caixaId":"7"}
```

Sem `@ArchbaseResponseErrorCode`, o `code` é o nome completo da classe. Para trocá-lo sem mexer na classe:

```properties
archbase.error.handling.codes.com.exemplo.dominio.RecursoNaoEncontradoException=NAO_ENCONTRADO
```

O corpo **não** tem `status`, `timestamp` nem `path`: o status está só na resposta HTTP.

### Alternativas para o status

- `throw new ResponseStatusException(HttpStatus.CONFLICT, "E-mail já cadastrado")` — o status e o `detail` (como
  `message`) são respeitados.
- `ArchbaseRuntimeException`, que recebe um `MessageSource` e um `HttpStatus` no construtor; útil quando a mensagem
  vem de um arquivo de mensagens. O `code` da resposta continua sendo o nome da classe, não o `getCode()` dela.

## 2. Validação de entrada (Bean Validation)

`@Valid` no corpo da requisição dá 400 com `fieldErrors`, sem código adicional:

```java
public record NovoClienteDto(@NotBlank String nome, @Email String email) {}

@PostMapping
public ClienteDto criar(@Valid @RequestBody NovoClienteDto dto) { ... }
```

```json
{
  "code": "VALIDATION_FAILED",
  "message": "A validação falhou para o objeto='novoClienteDto'. Contagem de erros: 1",
  "fieldErrors": [
    { "code": "REQUIRED_NOT_BLANK", "property": "nome", "message": "must not be blank", "rejectedValue": "" }
  ]
}
```

Também dão 400:

- `ConstraintViolationException` — validação de método ou a validação do Hibernate no commit, mesmo quando chega
  embrulhada (como causa, até 10 níveis) numa `TransactionSystemException`;
- `HttpMessageNotReadableException` (JSON malformado), `TypeMismatchException` (`?idade=abc`).

Para trocar o código ou a mensagem de um erro de campo:

```properties
archbase.error.handling.codes.email.Email=EMAIL_INVALIDO
archbase.error.handling.messages.email.Email=Informe um e-mail válido
```

## 3. Validação de domínio (`validate()`)

Entidades de domínio (`DomainEntityBase`) devolvem um `ValidationResult` em `validate()` — ver
[archbase-validation](/docs/modulos/validation). O resultado **não** é convertido em resposta sozinho: lance uma
exceção sua com o status desejado e, se quiser, exponha os erros como propriedade.

```java
import br.com.archbase.ddd.domain.contracts.ValidationError;
import br.com.archbase.ddd.domain.contracts.ValidationResult;
import br.com.archbase.error.annotations.ArchbaseResponseErrorCode;
import br.com.archbase.error.annotations.ArchbaseResponseErrorProperty;

@ResponseStatus(HttpStatus.BAD_REQUEST)
@ArchbaseResponseErrorCode("DOMINIO_INVALIDO")
public class DominioInvalidoException extends RuntimeException {

    @ArchbaseResponseErrorProperty("erros")
    private final List<String> erros;

    public DominioInvalidoException(ValidationResult resultado) {
        super("Dados inválidos");
        this.erros = resultado.getErrors().stream()
                .map(e -> e.getField() + ": " + e.getMessage())
                .toList();
    }
}

ValidationResult resultado = pedido.validate();
if (!resultado.isValid()) {
    throw new DominioInvalidoException(resultado);
}
```

As exceções `ArchbaseValidationException` do `archbase-validation` não têm `@ResponseStatus`: lançadas como estão,
respondem **500**.

## 4. Segurança

Não precisa tratar nada:

| Situação | Status | `code` |
|---|---|---|
| `@HasPermission` negado (`AuthorizationDeniedException`) ou `AccessDeniedException` | 403 | `ACCESS_DENIED` |
| Sem autenticação no contexto (`AuthenticationCredentialsNotFoundException`, `InsufficientAuthenticationException`) | 401 | `AUTH_CREDENTIALS_NOT_FOUND`, `INSUFFICIENT_AUTHENTICATION` |
| `BadCredentialsException`, `LockedException`, `DisabledException` etc. lançadas no controller | 400 | `BAD_CREDENTIALS`, `ACCOUNT_LOCKED`, ... |

Erros que acontecem nos **filtros** do Spring Security (token ausente ou inválido) não chegam ao controller e não
passam por este módulo.

## 5. Conflito de versão

`ObjectOptimisticLockingFailureException` (campo `@Version` desatualizado) vira 409 com `code`
`OPTIMISTIC_LOCKING_ERROR` e as propriedades `identifier` e `persistentClassName`.

## 6. Exceção de terceiros: handler próprio

Para uma exceção que você não controla (sem `@ResponseStatus`), escreva um handler e dê `@Order` a ele:

```java
@Component
@Order(0)
public class IntegridadeHandler extends AbstractArchbaseApiExceptionHandler {

    public IntegridadeHandler(ArchbaseErrorHandlingProperties properties) {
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

Imports: `br.com.archbase.error.handling.ArchbaseApiErrorResponse`,
`br.com.archbase.error.handling.ArchbaseErrorHandlingProperties`,
`br.com.archbase.error.handling.handler.AbstractArchbaseApiExceptionHandler`.

## 7. Produção

```properties
# troca a mensagem dos 5xx por "Erro interno do servidor" (o log continua com a mensagem real)
archbase.error.handling.hide-server-error-messages=true
# pilha completa nos 5xx; os 4xx continuam em WARN, com pilha só em DEBUG
archbase.error.handling.exception-logging=WITH_STACKTRACE
```

Sem `hide-server-error-messages=true`, a mensagem de um 500 (SQL, nomes de classe) vai para o cliente.

## 8. Testando

Exceções de serviço se testam com AssertJ, sem Spring:

```java
assertThatThrownBy(() -> service.fechar("7"))
        .isInstanceOf(CaixaAbertoException.class)
        .hasMessageContaining("ainda está aberto");
```

A resposta HTTP se testa com `MockMvc` num contexto que carregue a auto-configuração do módulo (por exemplo
`@SpringBootTest` + `@AutoConfigureMockMvc`):

```java
mockMvc.perform(post("/api/v1/caixas/7/fechar"))
        .andExpect(status().isUnprocessableEntity())
        .andExpect(jsonPath("$.code").value("CAIXA_ABERTO"))
        .andExpect(jsonPath("$.caixaId").value("7"));
```

## Próximos passos

- [archbase-error-handling](/docs/modulos/error-handling) — referência completa
- [archbase-validation](/docs/modulos/validation)
- [Testes](/docs/guias/testing)
