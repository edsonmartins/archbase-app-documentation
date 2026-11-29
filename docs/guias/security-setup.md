---
title: Configuração de Segurança
sidebar_position: 7
---

# Guia de Segurança

Do zero até endpoints protegidos com `archbase-security` 3.5.0: dependência, propriedades, login, anotações,
concessão de permissões, endpoints públicos e testes. A referência completa do módulo está em
[archbase-security](/docs/modulos/security).

:::info O que o framework já entrega
Você **não** escreve controller de login, refresh, logout, reset de senha nem MFA: eles vêm prontos em
`/api/v1/auth/**` e `/api/v1/mfa/**`. Também não precisa de `@ControllerAdvice` para erros de segurança — o
`archbase-error-handling` responde 401/403 com código. O seu trabalho é configurar, anotar e conceder.
:::

## 1. Dependência

```xml
<dependency>
    <groupId>br.com.archbase</groupId>
    <artifactId>archbase-starter</artifactId>
    <version>3.5.0</version>
</dependency>
```

O `archbase-starter` traz core, segurança e multitenancy. A segurança fica ligada por padrão
(`archbase.security.enabled=true`).

## 2. Propriedades mínimas

Todas obrigatórias e **sem valor padrão**: sem elas a aplicação não sobe (placeholder não resolvido).

```properties
# Base64 padrão de >= 32 bytes (HS256). Gere com: openssl rand -base64 48
archbase.security.jwt.secret-key=${JWT_SECRET}
# Milissegundos
archbase.security.jwt.token-expiration=3600000
archbase.security.jwt.refresh-expiration=604800000

# Lidas pela configuração padrão. A whitelist pode ficar vazia, mas precisa existir.
archbase.security.whitelist=
archbase.security.cors.allowed-origins=https://app.exemplo.com
archbase.security.cors.allowed-methods=GET,POST,PUT,PATCH,DELETE,OPTIONS
archbase.security.cors.allowed-headers=Authorization,Content-Type,X-TENANT-ID,X-COMPANY-ID
archbase.security.cors.allow-credentials=true

# Pacotes dos controllers anotados. Sem ela, o catálogo fica vazio e toda @HasPermission nega.
archbase.security.scan-packages=com.suaempresa.seuapp
```

:::danger Nomes que não existem
`archbase.security.jwt.secret`, `archbase.security.jwt.expiration`, `archbase.security.method.enabled` e
`archbase.security.permission.cache.*` **não existem** — o código não os lê. Versões antigas desta documentação os
citavam.
:::

Se a aplicação usa MFA, configure também a chave AES do segredo TOTP:

```properties
archbase.security.crypto.key=${ARCHBASE_CRYPTO_KEY}   # Base64 de 16/24/32 bytes: openssl rand -base64 32
```

## 3. Login, refresh e logout

![Login, sessão e logout](/img/authentication-flow.svg)

```bash
# Login. tenantId é opcional: sem ele, o servidor descobre o tenant pelo e-mail.
curl -X POST https://api.exemplo.com/api/v1/auth/authenticate \
  -H "Content-Type: application/json" \
  -d '{"email":"ana@exemplo.com","password":"segredo","tenantId":"acme"}'
```

```json
{
  "access_token": "eyJ...",
  "refresh_token": "eyJ...",
  "expires_in": 1767225600000,
  "token_type": "BEARER",
  "user": { "...": "..." },
  "tenant": { "tenantId": "acme", "nome": null, "descricao": null }
}
```

```bash
# Chamada autenticada
curl https://api.exemplo.com/api/v1/veiculos -H "Authorization: Bearer $ACCESS_TOKEN"

# Renovação: o campo do corpo é "token". O par é rotacionado.
curl -X POST https://api.exemplo.com/api/v1/auth/refresh-token \
  -H "Content-Type: application/json" -d "{\"token\":\"$REFRESH_TOKEN\"}"

# Logout: revoga access e refresh de todas as sessões do usuário
curl -X POST https://api.exemplo.com/api/v1/auth/logout -H "Authorization: Bearer $ACCESS_TOKEN"
```

Pontos que costumam surpreender:

- `expires_in` é o **instante** de expiração em epoch ms, não uma duração.
- E-mail cadastrado em mais de um tenant, sem `tenantId` no corpo, responde `400 TENANT_SELECTION_REQUIRED`. O
  cabeçalho `X-TENANT-ID` **não** entra na escolha do tenant do login — mande `tenantId` no corpo. `/login` e
  `/login-flexible` também aceitam `tenantId`.
- Usuário com MFA recebe `mfa_required` e `challenge_token`; complete em `POST /api/v1/auth/mfa/verify` com
  `{"challengeToken": "...", "code": "123456"}`.
- Logout: se a aplicação já tem um endpoint em `/api/v1/auth/logout`, ele deixa de ser chamado (o `LogoutFilter`
  intercepta antes). Mude `archbase.security.logout.url` ou desligue com `archbase.security.logout.enabled=false`.

## 4. Protegendo endpoints

```java
import br.com.archbase.security.access.AccessLevel;
import br.com.archbase.security.annotation.ArchbaseResource;
import br.com.archbase.security.annotation.HasPermission;

@RestController
@RequestMapping("/api/v1/pedidos")
@ArchbaseResource(value = "vendas.pedido", description = "Pedido de venda")
public class PedidoController {

    private final PedidoService pedidoService;

    public PedidoController(PedidoService pedidoService) {
        this.pedidoService = pedidoService;
    }

    @GetMapping
    @HasPermission(action = "view", description = "Listar pedidos")
    public Page<PedidoDto> listar(Pageable pageable) {
        return pedidoService.listar(pageable);
    }

    @PostMapping
    @HasPermission(action = "create", description = "Criar pedido")
    public ResponseEntity<PedidoDto> criar(@RequestBody PedidoDto dto) {
        return ResponseEntity.status(HttpStatus.CREATED).body(pedidoService.criar(dto));
    }

    @PostMapping("/{id}/cancelar")
    @HasPermission(action = "cancelar", description = "Cancelar pedido",
                   minimumLevel = AccessLevel.SUPERVISOR)
    public void cancelar(@PathVariable String id) {
        pedidoService.cancelar(id);
    }
}
```

- `@HasPermission` é **só de método** (`@Target(METHOD)`) — na classe, não compila. O recurso comum vai em
  `@ArchbaseResource`, na classe; `resource` vazio na anotação herda dele.
- `description` é **obrigatória**: vira a descrição da ação que o administrador lê ao conceder.
- `minimumLevel` só tem efeito com `archbase.security.access-level.enabled=true`.
- Para restringir por perfil ou papel, some `@RequireProfile` / `@RequireRole` (pacote
  `br.com.archbase.security.annotations`), que aceitam também a classe. Elas só **negam**: quem concede é
  `@HasPermission`. `@RequireRole` exige um bean `ArchbaseRoleResolver` — ver
  [As anotações](/docs/modulos/security#as-anotações).

![Os cinco portões](/img/security-five-gates.svg)

### Primeira subida num sistema existente

A sincronização do catálogo **desativa** ações e recursos sem anotação correspondente. Num sistema que ainda não
anotou nada, ela desativaria o catálogo inteiro. Antes de anotar o primeiro endpoint:

```properties
archbase.security.sync.mode=report   # só registra em log o que faria
```

Leia a lista no log, confirme, e volte para `apply` (padrão).

## 5. Concedendo permissões

Na subida, cada `@HasPermission` vira um recurso + ação no catálogo (`SEGURANCA_RECURSO`, `SEGURANCA_ACAO`). Quem
concede é o administrador, a usuário, grupo ou perfil, sempre pelo **id da ação**:

```http
GET  /api/v1/resource/permissions                 lista o catálogo com os ids
POST /api/v1/resource/permissions                 concede
DELETE /api/v1/resource/permissions/{id}          revoga
```

```json
{ "actionId": "<id da ação>", "securityId": "<id do usuário, grupo ou perfil>", "type": "GROUP" }
```

`type` é `USER`, `GROUP` ou `PROFILE`. O corpo aceita também `effect` (`GRANT` ou `DENY` — a negação vence qualquer
concessão) e `companyId` / `projectId` para estreitar o escopo.

Usuário sem concessão recebe **403 `ACCESS_DENIED`**. Para descobrir por quê, ligue temporariamente
`archbase.security.diagnostics.enabled=true` e use, como administrador:

```http
POST /api/v1/security/diagnostics/simulate
{ "email": "ana@exemplo.com", "resource": "vendas.pedido", "action": "cancelar" }
```

A resposta diz em que portão parou (`NO_GRANT`, `LEVEL_TOO_LOW`, `EXPLICIT_DENY`, `OUT_OF_SCOPE`…).

## 6. Endpoints públicos

Endpoint público vai na whitelist — **não** em anotação:

```properties
archbase.security.whitelist=/api/v1/public/**,/api/v1/webhook/**
```

- `@PermitAll`, `@RolesAllowed` e `@Secured` são **ignorados** (o `MethodSecurityConfig` liga só `prePostEnabled`).
- A whitelist libera o caminho, mas não desliga anotação de método: um endpoint público com `@HasPermission` continua
  negando quem não está autenticado.
- A configuração padrão já libera `/api/v1/auth/**`, `/api/v1/apiToken/activate` e `/error`, mais grupos controlados
  por `archbase.security.public-paths.*` (Swagger, `/actuator/**`, arquivos estáticos, auto-cadastro e rotas legadas —
  todos `true` por padrão). Feche o que não usa: ver [Endurecimento](/docs/configuracao/security-hardening).
- Na subida sai a linha de log `Superfície anônima da API`, com tudo o que ficou acessível sem autenticação.

## 7. Usuário autenticado no código

```java
import br.com.archbase.ddd.context.ArchbaseTenantContext;
import br.com.archbase.security.auth.ArchbaseCurrentUser;
import br.com.archbase.security.persistence.UserEntity;
import org.springframework.security.core.context.SecurityContextHolder;

@Service
public class PedidoService {

    public PedidoDto criar(PedidoDto dto) {
        UserEntity usuario = ArchbaseCurrentUser
                .of(SecurityContextHolder.getContext().getAuthentication())
                .orElseThrow(() -> new IllegalStateException("Sem usuário local autenticado"));
        String tenantId = ArchbaseTenantContext.getTenantId();
        // ...
    }
}
```

`ArchbaseCurrentUser.of` cobre login local, token de API e IdP externo com usuário vinculado. Num controller, também
dá para receber `@AuthenticationPrincipal UserEntity usuario`, mas só nas autenticações cujo principal é `UserEntity`.

## 8. Configuração própria da cadeia

Antes de substituir a cadeia padrão, veja se uma propriedade resolve: whitelist, `public-paths.*`, `cors.*` e
`logout.*`. Substituir faz a aplicação **perder todas essas propriedades**.

```java
import br.com.archbase.security.config.ArchbaseJwtAuthenticationFilter;
import br.com.archbase.security.config.BaseArchbaseSecurityConfiguration;
import br.com.archbase.security.config.CustomAccessDeniedHandler;
import br.com.archbase.security.config.CustomSecurityConfiguration;
import org.springframework.context.annotation.Configuration;
import org.springframework.security.config.annotation.web.builders.HttpSecurity;
import org.springframework.security.config.annotation.web.configuration.EnableWebSecurity;

import java.util.List;

@Configuration
@EnableWebSecurity
public class MinhaConfiguracaoSeguranca extends BaseArchbaseSecurityConfiguration
                                        implements CustomSecurityConfiguration {

    private final CustomAccessDeniedHandler accessDeniedHandler;
    private final ArchbaseJwtAuthenticationFilter jwtAuthenticationFilter;

    public MinhaConfiguracaoSeguranca(CustomAccessDeniedHandler accessDeniedHandler,
                                      ArchbaseJwtAuthenticationFilter jwtAuthenticationFilter) {
        this.accessDeniedHandler = accessDeniedHandler;
        this.jwtAuthenticationFilter = jwtAuthenticationFilter;
    }

    @Override
    protected CustomAccessDeniedHandler getAccessDeniedHandler() { return accessDeniedHandler; }

    @Override
    protected ArchbaseJwtAuthenticationFilter getJwtAuthenticationFilter() { return jwtAuthenticationFilter; }

    @Override
    protected List<String> getAllowedOrigins() { return List.of("https://app.exemplo.com"); }

    @Override
    protected List<String> getAllowedMethods() { return List.of("GET", "POST", "PUT", "PATCH", "DELETE", "OPTIONS"); }

    @Override
    protected List<String> getAllowedHeaders() {
        return List.of("Authorization", "Content-Type", "X-TENANT-ID", "X-COMPANY-ID");
    }

    @Override
    protected boolean getAllowCredentials() { return true; }

    /** A lista INTEIRA do que fica anônimo: nada da whitelist padrão é herdado. */
    @Override
    protected List<String> getWhiteListUrls() {
        return List.of("/api/v1/auth/**", "/api/v1/apiToken/activate", "/error", "/actuator/health");
    }

    /** Exceções que voltam a exigir autenticação dentro de um padrão liberado. */
    @Override
    protected List<String> getProtectedPathsWithinWhitelist() {
        return List.of("/api/v1/auth/register");
    }

    @Override
    protected void configureAuthorizationRules(HttpSecurity http) throws Exception {
        http.authorizeHttpRequests(auth -> auth
                .requestMatchers("/api/v1/interno/**").denyAll()
                .anyRequest().authenticated());
    }
}
```

- Nas regras de URL, use só `permitAll()`, `authenticated()` e `denyAll()`: `hasRole`/`hasAuthority` **negam sempre**
  (`UserEntity.getAuthorities()` é vazio).
- Não sobrescreva `configure(HttpSecurity)` sem chamar `super.configure(http)`: você perde logout, entry point (token
  expirado viraria 403) e as exceções da whitelist.
- As anotações continuam valendo: o `MethodSecurityConfig` não depende da cadeia de filtros.

![Cadeia de segurança](/img/security-filter-chain.svg)

## 9. Token de API (integrações)

```http
POST /api/v1/apiToken/create?email=integracao@exemplo.com&expirationDate=2027-12-31T23:59:59&name=ERP&description=Integração ERP
```

A resposta traz o valor **uma única vez** (só o hash é gravado); o token nasce inativo e é ativado por
`GET /api/v1/apiToken/activate?token=...&tenantId=...`. Uso:

```bash
curl https://api.exemplo.com/api/v1/pedidos -H "Authorization: Bearer 3f2b8c1e-0d4a-4c55-9b7e-2a1f6c9d8e70"
```

A requisição roda como o usuário dono do token, com as permissões dele. Criação, revogação e listagem são endpoints
administrativos: com o padrão `archbase.security.admin-endpoints.policy=permit`, qualquer autenticado os chama.

## 10. Senha

| Fluxo | Endpoint | Observação |
|---|---|---|
| Esqueci a senha | `POST /api/v1/auth/sendResetPasswordEmail/{email}` e `POST /api/v1/auth/resetPassword` (`email`, `passwordResetToken`, `newPassword`) | Código de 8 dígitos, 1 hora. O e-mail é enviado pela sua implementação de `ArchbaseEmailService` — o bean padrão lança `UnsupportedOperationException` |
| Troca autenticada | `PATCH /api/v1/user` (`currentPassword`, `newPassword`, `confirmationPassword`) | Recusa responde **400** com a mensagem (antes da 3.5.0, 500). Não desloga, salvo com `password-change.revoke-sessions=true` |

A política de força (`archbase.security.password.*`) vem inteiramente desligada.

## 11. Respostas de erro

| Situação | Status e código |
|---|---|
| Sem token, token inválido ou expirado | `401` |
| Token revogado (logout, outro login de sessão única) | `401` com `SESSAO_ENCERRADA` |
| Anotação negou | `403 ACCESS_DENIED` |
| `X-TENANT-ID` diferente do tenant do token | `401` (JWT próprio, token de API) ou `403 TENANT_MISMATCH` (token externo) |
| Empresa alheia com `company.validation=enforce` | `403 COMPANY_NOT_ALLOWED` |
| Login: senha errada / credencial expirada / tentativas | `401` / `403 CREDENTIALS_EXPIRED` / `429 TOO_MANY_ATTEMPTS` |

## 12. Testes

`@WithMockArchbaseUser` (`archbase-test-utils`) põe no contexto um `ArchbaseTestPrincipal`, que **não** é
`UserEntity`. Serve para lógica que só precisa de alguém autenticado; endpoints com `@HasPermission` **negam** com ele
(`PRINCIPAL_NOT_SUPPORTED`). Para testar autorização, grave o usuário, a ação e a concessão no banco de teste e chame
pela API com o token do login:

```java
@SpringBootTest
@AutoConfigureMockMvc
class PedidoSecurityTest {

    @Autowired MockMvc mockMvc;

    @Test
    void semTokenResponde401() throws Exception {
        mockMvc.perform(get("/api/v1/pedidos")).andExpect(status().isUnauthorized());
    }

    @Test
    void semConcessaoResponde403() throws Exception {
        String token = loginComo("sem-permissao@exemplo.com", "senha");   // POST /api/v1/auth/authenticate
        mockMvc.perform(get("/api/v1/pedidos").header("Authorization", "Bearer " + token))
               .andExpect(status().isForbidden());
    }

    // O usuário precisa existir no banco de teste (tabela SEGURANCA), com senha BCrypt.
    private String loginComo(String email, String senha) throws Exception {
        String corpo = mockMvc.perform(post("/api/v1/auth/authenticate")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"email\":\"" + email + "\",\"password\":\"" + senha + "\"}"))
                .andExpect(status().isOk())
                .andReturn().getResponse().getContentAsString();
        return JsonPath.read(corpo, "$.access_token");   // com.jayway.jsonpath.JsonPath
    }
}
```

## 13. Antes de produção

Atualizar a dependência **não liga** as proteções: várias vêm com padrão compatível e ficam inertes (o log de subida
lista quais). Siga [Endurecimento de segurança](/docs/configuracao/security-hardening).

## Próximos passos

- [Módulo archbase-security](/docs/modulos/security) — referência
- [Configuração de Segurança](/docs/configuracao/security-config) — todas as propriedades
- [Multi-Tenancy](/docs/guias/multitenancy-setup) — tenant e empresa nas requisições
- [archbase-security-oidc](/docs/modulos/security-oidc) — login por IdP externo
