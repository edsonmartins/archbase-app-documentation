---
title: archbase-offline-sync
sidebar_position: 23
---

# archbase-offline-sync

Backend do protocolo **batch offline-first**: o cliente (por exemplo, um app Flutter com o módulo `archbase_offline`
do `archbase_flutter`) acumula operações sem rede e as envia em lote. O servidor processa cada operação na própria
transação e devolve um ACK por operação.

- **Transação por operação** (`REQUIRES_NEW`): uma falha ou conflito reverte só aquela operação, nunca o lote.
- **Idempotência durável** na tabela `processed_sync_operation`: o reenvio de uma operação já aplicada não a
  reexecuta (volta `SKIPPED`).
- **Resultado tipado**: `PROCESSED`, `SKIPPED`, `CONFLICT`, `BLOCKED`, `REJECTED` ou `FAILED` (`SyncOpStatus`).

## Instalação

```xml
<dependency>
    <groupId>br.com.archbase</groupId>
    <artifactId>archbase-starter-offline-sync</artifactId>
    <version>4.1.1</version>
</dependency>
```

O starter traz `archbase-offline-sync`, `spring-data-jpa` e a auto-configuração. **Não há propriedade**: ele carrega
sempre que está no classpath (`ArchbaseOfflineSyncPackagesAutoConfiguration` e
`ArchbaseOfflineSyncAutoConfiguration`, sem condição).

| Mecanismo | O que registra |
|---|---|
| `@ComponentScan` de `br.com.archbase.offline.sync.service` e `...offline.sync.web` | `SyncOperationProcessor`, `SyncOperationExecutor`, `SyncStatusQueryService`, `ProcessedSyncOperationCleanup` e `ArchbaseSyncController` |
| Pacote `...offline.sync.persistence` somado aos pacotes de auto-configuração do JPA | A entidade `ProcessedSyncOperation` e o `ProcessedSyncOperationRepository` |
| `@EnableJpaRepositories`, só se o repositório ainda não existe | `ProcessedSyncOperationRepository`, quando a aplicação declarou o próprio `@EnableJpaRepositories` |
| `@ConditionalOnMissingBean(AppVersionGate.class)` | `archbaseDefaultAppVersionGate`, que aceita qualquer versão |

A entidade e o repositório do módulo **somam** aos da aplicação. Até a 3.5.1 o starter declarava `@EntityScan` e
`@EnableJpaRepositories` próprios, e adicioná-lo fazia sumir os repositórios da aplicação.

### Sem o starter

Só com `archbase-offline-sync`, nada é registrado: a aplicação varre `br.com.archbase.offline.sync.service` e
`br.com.archbase.offline.sync.web` (ou declara os beans) e inclui `br.com.archbase.offline.sync.persistence` nas
entidades e repositórios.

## O que a aplicação fornece

| O quê | Por quê |
|---|---|
| Bean `SyncTenantProvider` | **Obrigatório**: `String currentTenantId()`. Sem ele, a aplicação não sobe. Delegue ao `ArchbaseTenantContext` |
| Um bean `SyncOperationHandler` por tipo de operação | Tipo sem handler volta `REJECTED` |
| Bean `SyncUserProvider` | Opcional: `String currentUserId()`, gravado no registro de idempotência. Se faltar ou lançar, grava `null` |
| Bean `AppVersionGate` | Opcional: `void check(String appVersion)`. Para forçar atualização, lance `SyncAppVersionIncompatibleException` (HTTP 426) |
| Tabela `processed_sync_operation` | Script `db/archbase-offline-sync/V001__processed_sync_operation.sql` (ver abaixo) |
| `@EnableScheduling` | Só para a limpeza diária rodar |

```java
import br.com.archbase.ddd.context.ArchbaseTenantContext;
import br.com.archbase.offline.sync.spi.SyncTenantProvider;

@Component
class TenantDoSync implements SyncTenantProvider {
    @Override
    public String currentTenantId() {
        return ArchbaseTenantContext.getTenantId();
    }
}
```

### Handlers

```java
import br.com.archbase.offline.sync.dto.SyncOperationDTO;
import br.com.archbase.offline.sync.spi.SyncConflictSupport;
import br.com.archbase.offline.sync.spi.SyncHandlerResult;
import br.com.archbase.offline.sync.spi.SyncOperationHandler;

@Component
class VisitCheckInHandler implements SyncOperationHandler {

    private final VisitaService visitas;

    VisitCheckInHandler(VisitaService visitas) {
        this.visitas = visitas;
    }

    @Override
    public String type() {
        return "VISIT_CHECK_IN";
    }

    @Override
    public SyncHandlerResult handle(SyncOperationDTO op) {
        Visita visita = visitas.buscar(op.aggregateId);
        SyncConflictSupport.checkVersion("Visita", op.aggregateId, op.baseVersion, visita.getVersion());
        Long novaVersao = visitas.registrarCheckIn(visita, op.payload);
        return SyncHandlerResult.version(novaVersao);
    }
}
```

- O handler roda dentro da transação `REQUIRES_NEW` da operação. Para sinalizar o resultado, **lance** a exceção;
  não a capture: `SyncSkippedException` (já aplicado, nada a fazer), `SyncConflictException` (versão ou estado
  incompatível), `SyncRejectedException` (erro de negócio terminal). Qualquer outra `RuntimeException` vira `FAILED`.
- `SyncHandlerResult.version(v)` devolve ao cliente a nova versão; `SyncHandlerResult.ok()`, sem versão.
- `op.payload` é um `JsonNode` do **Jackson 2** (`com.fasterxml.jackson.databind.JsonNode`), lido também pelo
  Jackson 3 que o Spring MVC do Boot 4 usa no corpo da requisição. Até a 3.5.1 o Jackson 3 não construía esse tipo e
  todo lote com `payload` era recusado com 400 antes de chegar ao handler.
- Os handlers são indexados por `type()`. Dois handlers com o mesmo tipo não são recusados: o último vence.
- `SyncConflictSupport` traz três verificações que lançam a exceção certa: `checkVersion` (versão base diferente →
  `CONFLICT`), `checkNotDeleted` (registro já apagado → `SKIPPED`) e `checkLww` (last-write-wins: data do cliente
  não é mais nova → `SKIPPED`).
- `ArchbaseSyncableEntity` (`@MappedSuperclass`) é uma base opcional para entidades sincronizáveis: `id` texto
  (gerado no cliente), `@Version version`, `clientUpdatedAt`, `deletedAt` e `softDelete(...)`.

:::warning Não escreva outro controller
Com o starter, `POST /api/v1/sync/operations` já existe. Um segundo mapeamento idêntico impede a subida.
:::

## Endpoints

`ArchbaseSyncController`, base `/api/v1/sync`. As rotas ficam sob a segurança da aplicação como qualquer outra; o
módulo não as libera nem as protege.

### `POST /api/v1/sync/operations`

Lê o cabeçalho `X-App-Version` e passa pelo `AppVersionGate` antes de processar o lote.

```json
{
  "deviceId": "tablet-17",
  "operations": [
    {
      "id": "0f9c...-op1",
      "type": "VISIT_CHECK_IN",
      "aggregateId": "visita-42",
      "payload": { "lat": -23.5, "lng": -46.6 },
      "baseVersion": 3,
      "dependsOn": null,
      "clientCreatedAt": "2026-11-27T14:03:00Z"
    }
  ]
}
```

```json
{
  "serverTime": "2026-11-28T10:00:00Z",
  "results": [
    { "id": "0f9c...-op1", "status": "PROCESSED", "serverVersion": 4 }
  ],
  "counts": { "PROCESSED": 1, "SKIPPED": 0, "CONFLICT": 0, "BLOCKED": 0, "REJECTED": 0, "FAILED": 0 }
}
```

Cada `results[]` (`SyncAckDTO`) tem `id`, `status` e, conforme o caso, `serverVersion`, `error`, `dependsOn` ou
`conflict` (o detalhe da `SyncConflictException`: `entityType`, `entityId`, `baseVersion`, `serverVersion`).
`counts` sempre traz todos os estados.

O campo `atomic` do pedido existe em `SyncBatchRequestDTO`, mas **não é lido**: o processamento é sempre por
operação.

### Como cada operação é decidida

![Decisão de uma operação do lote, do pedido ao ACK](/img/offline-sync-ack.svg)

As operações são processadas na ordem do lote:

1. **`BLOCKED`**: o `dependsOn` aponta para uma operação **do mesmo lote** que não terminou `PROCESSED` nem
   `SKIPPED`. Dependência ausente do lote é tida como satisfeita.
2. **`SKIPPED`**: `(tenant, id)` já está em `processed_sync_operation` (reenvio).
3. **`REJECTED`**: não há handler para o `type`.
4. **`PROCESSED`**: o handler retornou; o registro de idempotência é gravado no mesmo commit do efeito de domínio.
5. Exceções do handler, traduzidas depois do rollback da operação: `SyncSkippedException` → `SKIPPED` (gravado no
   registro, em nova transação), `SyncConflictException` → `CONFLICT`, `SyncRejectedException` → `REJECTED`, outra
   `RuntimeException` → `FAILED` (o cliente reenvia).

`CONFLICT`, `REJECTED` e `FAILED` não são gravados: um reenvio da mesma operação é processado de novo.

### `POST /api/v1/sync/operations/status`

Reconciliação, para o caso "o servidor commitou mas a resposta se perdeu". Recebe `{"operationIds": [...]}` e devolve
`{"processed": [...]}` com os ids que já estão no registro de idempotência do tenant corrente (`PROCESSED` ou
`SKIPPED`). Não reexecuta nada.

## Tabela de idempotência

Aplique o script `db/archbase-offline-sync/V001__processed_sync_operation.sql` (está no jar) nas migrações da
aplicação, renumerando para a sua sequência — ele fica fora das locations do Flyway. Chave primária
`(tenant_id, operation_id)`, `status` restrito a `PROCESSED`/`SKIPPED`.

:::warning Script copiado antes da 4.0.0
Até a 3.5.1 o `V001` não criava a coluna `user_id`, que a entidade `ProcessedSyncOperation` mapeia desde a 3.0.10:
o `INSERT` do registro falhava e nenhuma operação chegava a `PROCESSED` (com
`spring.jpa.hibernate.ddl-auto=validate`, a aplicação nem subia). O script atual já a cria. Se você copiou o antigo,
acrescente uma migração:

```sql
ALTER TABLE processed_sync_operation ADD COLUMN user_id VARCHAR(64);
```
:::

`ProcessedSyncOperationCleanup` remove, todo dia às 03:00 (`@Scheduled(cron = "0 0 3 * * *")`), registros com mais
de 90 dias. A retenção é fixa no código. Sem `@EnableScheduling` na aplicação, a limpeza não roda.
