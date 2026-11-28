---
title: archbase-controlplane
sidebar_position: 6
---

# archbase-controlplane

Liga uma aplicação Archbase ao **Control Plane**: aceita o token de sessão do tenant emitido por ele, valida licença,
assentos e entitlements, e recebe comandos de provisionamento por MQTT. Publica métricas no Micrometer e traz regras
de alerta prontas.

**Opt-in**: sem `archbase.controlplane.enabled=true`, nenhum bean do módulo é criado e a aplicação se comporta como
antes.

:::warning Implantação
Com o módulo ligado e **sem licença**, a instância entra em modo restrito: toda escrita é recusada com
`LICENSE_EXPIRED`. Comece com `archbase.controlplane.restricted-mode.enforcement=report`, confira nos logs
(`controlplane.restricted.would_deny`) e só então passe para `enforce`.
:::

## Exemplo mínimo

```xml
<dependency>
    <groupId>br.com.archbase</groupId>
    <artifactId>archbase-controlplane</artifactId>
    <version>3.5.0</version>
</dependency>
```

```properties
archbase.controlplane.enabled=true
archbase.controlplane.url=${CP_URL}
archbase.controlplane.public-url=${INSTANCE_PUBLIC_URL}
archbase.controlplane.product=powerview
archbase.controlplane.jwks.url=${CP_URL}/.well-known/jwks.json
archbase.controlplane.jwks.local-path=/var/lib/powerview/cp-jwks.json
archbase.controlplane.legacy-jwt=accept
archbase.controlplane.instance-id=${CP_INSTANCE_ID}
archbase.controlplane.license.path=/var/lib/powerview/cp-license.jws
archbase.controlplane.restricted-mode.enforcement=report   # enforce depois de validar
archbase.controlplane.instance-credential=${CP_INSTANCE_CREDENTIAL}
archbase.controlplane.product-version=${APP_VERSION}
archbase.controlplane.mqtt.uri=ssl://broker.controlplane:8883   # ou wss://broker.controlplane:443/mqtt

# Obrigatório com o módulo ligado: nenhum caminho pode cair no tenant padrão.
archbase.app.tenant.fail-on-missing=true
```

A aplicação **não sobe** se faltar `url` (ou `issuer`), `public-url`, `product`, uma fonte de chaves (`jwks.url` e/ou
`jwks.local-path`) ou `archbase.app.tenant.fail-on-missing=true`. Todos os problemas são listados de uma vez.

## Usando na aplicação

```java
import br.com.archbase.controlplane.ControlPlane;
import br.com.archbase.controlplane.access.AdminScope;
import br.com.archbase.controlplane.access.ExportOperation;
import br.com.archbase.controlplane.access.RequiresAdmin;
import br.com.archbase.controlplane.access.RequiresEntitlement;
import br.com.archbase.controlplane.access.RequiresSeat;
import br.com.archbase.controlplane.session.TenantSession;

@RestController
class RelatorioController {

    @GetMapping("/api/relatorios")
    public List<Relatorio> listar() {
        TenantSession sessao = ControlPlane.currentSession(); // userId, email, tenantId, adminRole, seatId
        ...
    }

    @PostMapping("/api/configuracoes")
    @RequiresAdmin                                    // tenant_admin ou client_admin
    public void configurar(...) { ... }

    @DeleteMapping("/api/tenants/{id}")
    @RequiresAdmin(AdminScope.CLIENT)                 // só client_admin
    public void remover(...) { ... }

    @GetMapping("/api/relatorios/excel")
    @RequiresEntitlement("powerview.export_excel")    // 403 NOT_ENTITLED sem o entitlement
    public byte[] excel() { ... }

    @GetMapping("/api/painel")
    @RequiresSeat                                     // 403 NO_SEAT sem assento
    public Painel painel() { ... }

    @PostMapping("/api/relatorios/exportar")
    @ExportOperation                                  // POST que só lê: liberado no modo restrito
    public byte[] exportar(@RequestBody Filtro filtro) { ... }
}
```

```java
boolean can   = ControlPlane.entitlements().can("powerview.export_excel");
long    limit = ControlPlane.entitlements().value("powerview.assentos");
boolean seat  = ControlPlane.seats().check(userId);
TenantState state = ControlPlane.tenantState();        // ACTIVE, DELINQUENT, SUSPENDED, UNKNOWN
LicenseStatus lic = ControlPlane.license().status();   // VALID, GRACE, EXPIRED

Usage uso = ControlPlane.entitlements().consume("copilot.ia_creditos", 120);
if (uso.exceeded()) { /* estouro é tolerado: o produto decide o que fazer */ }
```

As anotações do Control Plane são independentes do core de cinco portões: `@HasPermission` continua valendo e
decidindo pelo catálogo do `archbase-security`.

## Token de sessão

![Token de sessão e modo restrito](/img/controlplane-token.svg)

JWS assinado com **Ed25519**, validado a cada requisição só com as chaves em memória, sem consultar o banco:

| Claim | Regra |
|---|---|
| `kid` (cabeçalho) | Chave do JWKS. `kid` desconhecido dispara uma busca; sem a chave depois disso, `UNKNOWN_KEY` |
| `iss` | Igual ao configurado, senão `WRONG_ISSUER` |
| `aud` | Contém `public-url`, senão `WRONG_AUDIENCE` |
| `exp` | Obrigatório; vencido dá `TOKEN_EXPIRED` |
| `sub` | Id do usuário no Control Plane (não o e-mail) |
| `email` | E-mail verificado; usado para achar o usuário local no primeiro acesso |
| `tnt` | Obrigatório no token de sessão (`403 TENANT_REQUIRED`). `X-TENANT-ID` diferente dá `TENANT_MISMATCH` |
| `adm` | `member`, `tenant_admin` ou `client_admin`; ausente vira `member`. Authority `ROLE_CP_<PAPEL>` |
| `seat` | Opcional; exigido com `seat-required=true` |
| `token_use` | `session` (ou ausente) ou `instance` |

**Token de instância** (`token_use=instance`): chamada serviço a serviço. O `sub` é a instância; o tenant vem de `tnt`
ou, na falta dele, do `X-TENANT-ID`, que passa a ser obrigatório. Recebe `ROLE_CP_INSTANCE` e nunca passa por
`@RequiresAdmin`.

**Usuário local.** O core de autorização só reconhece `UserEntity`, então o módulo resolve o usuário do produto, no
tenant do token: vínculo em `CONTROLPLANE_USUARIO`; id local igual ao `sub`; e-mail do token (gravando o vínculo).
Usuário desativado ou bloqueado é recusado com `USER_DISABLED`. **Sem usuário local, a requisição entra só com a
sessão**: `@HasPermission` nega e `@RequiresAdmin` continua valendo. No código, `ArchbaseCurrentUser.of(...)` devolve
vazio nesse caso.

**Recusas** têm corpo `{"status": ..., "error": "<CÓDIGO>", "code": "<CÓDIGO>", "message": "..."}`. 401 para token
inválido (`INVALID_TOKEN`, `INVALID_SIGNATURE`, `UNKNOWN_KEY`, `TOKEN_EXPIRED`, `WRONG_ISSUER`, `WRONG_AUDIENCE`) — o
sinal para o cliente renovar a sessão; 403 para o resto (`TENANT_REQUIRED`, `TENANT_MISMATCH`, `NO_SEAT`,
`USER_DISABLED`, `NOT_ADMIN`), que não se resolve renovando.

### Convivência com o JWT do Archbase e com o OIDC

- `legacy-jwt=accept`: o token do Control Plane (EdDSA) e o JWT próprio (HS256) funcionam no mesmo deploy, com
  prioridade para o do Control Plane. Sem `X-TENANT-ID`, o JWT próprio usa o tenant do próprio claim, nunca o tenant
  padrão.
- `legacy-jwt=reject`: o JWT próprio deixa de autenticar e as rotas de login local respondem `404
  LOCAL_LOGIN_DISABLED` (`/api/v1/auth/authenticate`, `/login`, `/login-flexible`, `/login-social`, `/mfa/verify`,
  `/refresh-token`, `/register`, `/resetPassword`, `/sendResetPasswordEmail/**` e `/tenants`). Vale para o deploy
  inteiro, mesmo com o [archbase-security-oidc](./security-oidc) ligado.
- O token de API do Archbase (UUID) não é afetado.
- Com o OIDC no mesmo deploy, o Control Plane (`@Order` 100) assume os tokens EdDSA e o OIDC (200) os demais.

## Licença, entitlements e assentos

Licença e estado do tenant ficam em memória e no banco (`CONTROLPLANE_LICENCA`, `CONTROLPLANE_TENANT`,
`CONTROLPLANE_CONSUMO`); nenhuma consulta por requisição vai ao Control Plane. Com ele fora do ar, o último estado vale
até o fim da carência.

| Situação | O que acontece |
|---|---|
| Licença `VALID` ou `GRACE` (até `exp + grace-period`) | Tudo funciona |
| Licença `EXPIRED` ou ausente | **Modo restrito**: `GET`/`HEAD`/`OPTIONS`, `@ExportOperation` e `restricted-mode.allowed-paths` passam; o resto recebe `403 LICENSE_EXPIRED`. Nada é apagado |
| Tenant `SUSPENDED` | Token emitido depois da suspensão recebe `403 TENANT_SUSPENDED`; a sessão anterior lê e exporta, mas não escreve |
| `@RequiresEntitlement` sem o entitlement | `403 NOT_ENTITLED` |
| `@RequiresSeat` | Exige `seat` no token e, se o Control Plane informou os assentos, que o usuário ainda esteja entre eles; senão `403 NO_SEAT` |
| `consume` | Sempre registra localmente; o estouro volta em `Usage.exceeded()` e no log, sem recusar |

O formato da licença (`LicenseVerifier`), do snapshot do tenant (`TenantSnapshot`) e dos comandos (`CommandVerifier`)
segue contratos assumidos a confirmar com as ADRs 0005, 0010 e 0014 do Control Plane; cada um está isolado numa classe.

## Provisionamento por MQTT

O módulo cuida do transporte; o produto implementa o que cada comando significa para o seu banco:

```java
import br.com.archbase.controlplane.provisioning.PresetDescriptor;
import br.com.archbase.controlplane.provisioning.ProvisionResult;
import br.com.archbase.controlplane.provisioning.TenantProvisioner;
import br.com.archbase.controlplane.provisioning.TenantSpec;

@Component
class PowerViewProvisioner implements TenantProvisioner {
    public ProvisionResult provision(TenantSpec spec)   { ... }   // cria o tenant a partir do preset
    public ProvisionResult update(TenantSpec spec)      { ... }   // edição, entitlements, assentos
    public ProvisionResult suspend(String tenantId)     { ... }
    public ProvisionResult resume(String tenantId)      { ... }
    public ProvisionResult deprovision(String tenantId) { ... }   // exporta e apaga
    public ProvisionResult reset(String tenantId)       { ... }   // demo: volta ao preset
    public List<PresetDescriptor> presets()             { ... }
}
```

Cada chamada roda numa transação, com `ArchbaseTenantContext` no tenant do comando. Devolver
`ProvisionResult.failed(motivo)` ou lançar exceção desfaz tudo e publica `failed`; o Control Plane reenvia. Um
`FeatureManifestProvider` opcional publica as chaves de entitlement que o produto entende.

| Tópico | Uso |
|---|---|
| `cp/v1/inst/{id}/cmd` | Comandos do Control Plane (assinados), QoS 1 |
| `cp/v1/inst/{id}/evt` | Resultado de cada comando (`applied`, `failed`, `rejected`), heartbeat e manifesto |
| `cp/v1/inst/{id}/status` | Retido: `online` ao conectar, `offline` ao parar e como Last Will |

Garantias:

- **Assinatura**: comando sem assinatura válida, ou endereçado a outra instância, não chama nada e é publicado como
  `rejected`.
- **Idempotência**: o id do comando (`jti`) vai para `CONTROLPLANE_COMANDO` na mesma transação do produto; repetição é
  publicada como `applied` com `duplicate: true`.
- **Entrega**: sessão persistente; o ack ao broker só sai depois do processamento.
- **Heartbeat** a cada `heartbeat.interval`, com fallback HTTPS quando o broker está fora.
- **Broker fora do ar na subida** não impede a aplicação de subir: a conexão é tentada em segundo plano.

## Configuração

| Propriedade | Padrão | Para que serve |
|---|---|---|
| `archbase.controlplane.enabled` | `false` | Liga o módulo |
| `archbase.controlplane.url` | — | Endereço do Control Plane; também o `iss` esperado, se `issuer` não for definido |
| `archbase.controlplane.issuer` | `url` | `iss` esperado no token |
| `archbase.controlplane.product` | — | Código do produto no catálogo |
| `archbase.controlplane.public-url` | — | URL pública da instância; o `aud` do token tem de contê-la |
| `archbase.controlplane.jwks.url` / `jwks.local-path` | — | JWKS e cópia local (lida na subida, regravada a cada busca) |
| `archbase.controlplane.jwks.refresh-min-interval` / `jwks.timeout` | `60s` / `5s` | Busca do JWKS |
| `archbase.controlplane.legacy-jwt` | `accept` | `accept` \| `reject` (desliga o login local) |
| `archbase.controlplane.clock-skew` | `30s` | Tolerância de relógio |
| `archbase.controlplane.seat-required` | `false` | Recusa token de sessão sem `seat` |
| `archbase.controlplane.schema.mode` | `apply` | `apply` cria as seis tabelas do módulo que faltarem; `off` (não há `report`) |
| `archbase.controlplane.instance-id` | — | Id da instância; a licença tem de ser dela |
| `archbase.controlplane.license.path` | — | Arquivo da licença (JWS), aplicado se for mais nova que a do banco |
| `archbase.controlplane.grace-period` | `7d` | Carência depois do `exp` da licença |
| `archbase.controlplane.restricted-mode.enforcement` | `enforce` | `enforce` recusa; `report` só registra |
| `archbase.controlplane.restricted-mode.allowed-paths` | `/api/v1/auth/**` | Caminhos liberados no modo restrito |
| `archbase.controlplane.instance-credential` | — | Senha no broker e Bearer do heartbeat HTTPS |
| `archbase.controlplane.product-version` | `desconhecida` | Mudou: presets e manifesto são publicados de novo |
| `archbase.controlplane.mqtt.uri` | — | Broker; vazio desliga o canal MQTT |
| `archbase.controlplane.mqtt.username` / `password` / `client-id` | `instance-id` / `instance-credential` / `instance-id` | Identidade no broker |
| `archbase.controlplane.mqtt.session-expiry` / `keep-alive` | `7d` / `60s` | Sessão MQTT |
| `archbase.controlplane.mqtt.reconnect-min-delay` / `reconnect-max-delay` | `1s` / `2m` | Reconexão |
| `archbase.controlplane.heartbeat.interval` | `5m` | Intervalo do heartbeat |
| `archbase.controlplane.heartbeat.url` | `{url}/api/v1/instances/{instance-id}/heartbeat` | Fallback HTTPS |

## Tabelas

Seis tabelas acessadas por JDBC, fora do JPA — `ddl-auto=validate` não passa a exigi-las: `CONTROLPLANE_USUARIO`,
`CONTROLPLANE_LICENCA`, `CONTROLPLANE_TENANT`, `CONTROLPLANE_CONSUMO`, `CONTROLPLANE_COMANDO` e `CONTROLPLANE_META`.
Com `schema.mode=apply` (padrão) são criadas na subida; com `off`, crie-as antes (o DDL está no
[README do módulo](https://github.com/edsonmartins/archbase-app-framework/blob/main/archbase-controlplane/README.md#tabelas-próprias)).

## Métricas e alertas

Cada caso de falha tem log estruturado (`controlplane.*`) e métrica no `MeterRegistry` da aplicação. Para expor em
formato Prometheus, adicione `spring-boot-starter-actuator` e `micrometer-registry-prometheus` e
`management.endpoints.web.exposure.include=health,prometheus`. Sem registry, nada quebra.

Principais métricas: `controlplane_license_status` (0 `VALID`, 1 `GRACE`, 2 `EXPIRED`),
`controlplane_restricted_denied_total`, `controlplane_jwks_keys` (0 = nenhum token aceito),
`controlplane_mqtt_connected`, `controlplane_heartbeat_total`, `controlplane_commands_total`,
`controlplane_token_rejected_total` e `controlplane_access_denied_total`. Nenhuma tem o tenant como tag. As regras de
alerta prontas, no formato do vmalert, estão em `archbase-controlplane/alerts/controlplane-alerts.yml`.

## Próximos passos

- [archbase-security](./security) — o SPI `ExternalBearerAuthenticator` e o core de autorização
- [archbase-security-oidc](./security-oidc) — IdP externo no mesmo deploy
- [README do módulo](https://github.com/edsonmartins/archbase-app-framework/blob/main/archbase-controlplane/README.md) — DDL, tabela completa de métricas e contratos
