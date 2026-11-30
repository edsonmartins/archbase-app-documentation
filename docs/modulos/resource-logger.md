---
title: archbase-resource-logger
sidebar_position: 21
---

# archbase-resource-logger

Aspecto que registra em log as chamadas a métodos de controller marcados com `@Logging`: argumentos, URL, usuário,
tempo de execução, retorno e exceção.

```xml
<dependency>
    <groupId>br.com.archbase</groupId>
    <artifactId>archbase-resource-logger</artifactId>
    <version>4.1.0</version>
</dependency>
```

Já vem no `archbase-starter-core`. Traz `spring-boot-starter-web`, `spring-security-core` (lê o usuário do
`SecurityContextHolder`), `aspectjweaver` e `jackson-databind`.

Para correlation id por requisição e MDC, veja [archbase-logging](/docs/modulos/logging) — são módulos independentes.

## Registro do aspecto

O módulo não tem auto-configuração nem propriedades. `SimpleArchbaseResourceAspect` é anotado com `@Aspect`, mas não
com `@Component`: alguém precisa declará-lo como bean.

- **Com `archbase-starter-core`**: `ArchbaseServerMvcConfiguration` declara o bean `genericControllerAspect`
  (`new SimpleArchbaseResourceAspect()`), desde que `archbase.web.mvc.enabled` não seja `false` (padrão `true`) e
  não exista um bean chamado `customWebMvcConfigurer`.
- **Sem o starter**, declare-o:

```java
import br.com.archbase.resource.logger.aspect.SimpleArchbaseResourceAspect;
import org.slf4j.LoggerFactory;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;

import java.util.Set;

@Configuration
public class LogConfig {

    @Bean
    public SimpleArchbaseResourceAspect resourceAspect() {
        SimpleArchbaseResourceAspect aspect = new SimpleArchbaseResourceAspect(
                LoggerFactory.getLogger("api.resource"));
        aspect.setCustomParamBlacklist(Set.of("cpf"));
        return aspect;
    }
}
```

Com o starter, não declare um segundo: os dois beans coexistiriam e cada chamada seria registrada duas vezes. Para
ajustar o aspecto do starter, injete o bean `genericControllerAspect` e chame os setters.

## Quais métodos são registrados

Nada é registrado sem `@Logging`. O aspecto (`@Around` e `@AfterThrowing`) age quando as três condições valem:

1. a classe é anotada com `@RestController` ou `@Controller`;
2. o método tem `@Logging`, ou a classe tem `@Logging`;
3. o método **não** tem `@NoLogging`, e a classe também não (salvo se o próprio método tiver `@Logging`).

`@Logging` e `@NoLogging` (`br.com.archbase.resource.logger.annotation`) aceitam método e classe.

```java
import br.com.archbase.resource.logger.annotation.Logging;
import br.com.archbase.resource.logger.annotation.NoLogging;

@RestController
@RequestMapping("/api/v1/clientes")
@Logging
public class ClienteController {

    @GetMapping("/{id}")
    public ClienteDto buscar(@PathVariable String id) { ... }   // registrado

    @NoLogging
    @PostMapping("/importar")
    public void importar(@RequestBody byte[] arquivo) { ... }   // não registrado
}

@RestController
@NoLogging                                                     // silencia a classe inteira
public class RelatorioController {

    @Logging                                                   // ... exceto este método
    @GetMapping("/api/v1/relatorios/{id}")
    public RelatorioDto buscar(@PathVariable String id) { ... }
}
```

## O que vai para o log

Tudo em nível INFO, exceto falha de serialização (WARN) e erro ao montar a mensagem de entrada (ERROR). O logger
padrão é `br.com.archbase.resource.logger.aspect.SimpleArchbaseResourceAspect`.

| Momento | Conteúdo |
|---|---|
| Antes | `metodo() chamado com argumentos: nome: [valor], ... chamado via url: [...], username: [...]` |
| Depois | `metodo() levou [N ms] para concluir` e `metodo() retornou: [...]` |
| Exceção | `metodo() lançou exceção: [toString da exceção]`, em INFO; a exceção segue para o chamador |

- **URL**: `request.getRequestURL()`, sem query string. **Usuário**: `Authentication.getName()` do
  `SecurityContextHolder`.
- **Argumentos**: por padrão, `toString()` do valor. `ByteArrayResource` e `MultipartFile` aparecem como tamanho em
  bytes. Argumentos `@RequestBody` são serializados em JSON quando o mapeamento do método declara
  `consumes = "application/json"` (vale `@PostMapping`, `@GetMapping` etc.).
- **Retorno**: `toString()`, ou JSON quando o mapeamento do método ou da classe declara
  `produces = "application/json"`; `void` aparece como `void`.

O JSON é gerado por um `JsonMapper` padrão do Jackson 3 (`tools.jackson`), não pelo `ObjectMapper` configurado na
aplicação.

### Mascaramento

Argumentos cujo **nome de parâmetro** está na lista abaixo (sem diferenciar maiúsculas) aparecem como `xxxxx`:

`password`, `passwd`, `senha`, `token`, `pwd`, `secret`, `authorization`, `api_key`, `apikey`, `access_token`,
`accesstoken`

| Setter | Efeito |
|---|---|
| `setCustomParamBlacklist(Set<String>)` | Acrescenta nomes à lista |
| `setParamBlacklistRegex(String)` | Acrescenta um padrão (casa com o nome inteiro) |
| `setDefaultScrubbedValue(String)` | Troca o `xxxxx` |
| `setEnableDataScrubbing(boolean)` | `false` desliga o mascaramento |
| `setLog(Logger)` | Troca o logger |

:::warning O mascaramento é só pelo nome do parâmetro
Campos dentro de um DTO (`@RequestBody`), do retorno ou da mensagem de exceção são registrados por inteiro. Um
`@RequestBody LoginRequest request` com senha vai para o log se o método for registrado e o corpo for serializado
(ou se o `toString()` do DTO incluir a senha). Não ponha `@Logging` em endpoints de credencial.
:::

## Limitações

- A resposta inteira vai para o log em INFO em todo método registrado. Use `@Logging` com parcimônia em endpoints que
  devolvem listas grandes ou dados pessoais.
- Até a 3.5.1: `@GetMapping`/`@PostMapping` não contavam para `consumes`/`produces` (corpo e retorno saíam por
  `toString()`); o logger padrão tinha a categoria `java.lang.String`; `@NoLogging` na classe não tinha efeito; e
  sem `Authentication` no contexto a linha de entrada era trocada por um ERROR.

## Próximos passos

- [archbase-logging](/docs/modulos/logging) — correlation id e `StructuredLogger`
- [archbase-starter](/docs/modulos/starter)
