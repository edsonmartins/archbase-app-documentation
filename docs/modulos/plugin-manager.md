---
title: archbase-plugin-manager
sidebar_position: 14
---

# archbase-plugin-manager

O módulo **archbase-plugin-manager** carrega plugins em tempo de execução, cada um no seu próprio class loader, e
descobre as extensões que eles contribuem para pontos de extensão da aplicação. A resolução de versões e dependências
usa o módulo `archbase-semver-implementation`.

O gerenciador é configurado **por código**: não há auto-configuração do Spring Boot nem propriedades `archbase.plugin.*`
no `application.properties`. Você instancia o gerenciador (ou o declara como `@Bean`) e chama `loadPlugins()` e
`startPlugins()`. As poucas configurações externas são **propriedades de sistema da JVM** (`-D...`), listadas
[abaixo](#propriedades-de-sistema).

## Instalação

```xml
<dependency>
    <groupId>br.com.archbase</groupId>
    <artifactId>archbase-plugin-manager</artifactId>
    <version>4.0.0</version>
</dependency>
```

Todos os tipos citados nesta página ficam em `br.com.archbase.plugin.manager` (integração com Spring em
`br.com.archbase.plugin.manager.spring`).

---

## Conceitos

| Tipo | Papel |
|------|-------|
| `ExtensionPoint` | interface marcadora: a interface (ou classe abstrata) que a aplicação expõe para ser estendida |
| `@Extension` | marca a classe que implementa um ponto de extensão |
| `ArchbasePlugin` | classe base do plugin; recebe `start()`, `stop()` e `delete()` |
| `ArchbasePluginManager` | carrega, resolve, inicia, para e descarrega plugins; devolve as extensões |
| `PluginWrapper` | o plugin carregado: descritor, estado, caminho e class loader |
| `PluginClassLoader` | um por plugin, *parent-last*: procura primeiro nas classes do plugin e só depois no class loader da aplicação |

---

## Ciclo de vida

![Ciclo de vida de um plugin: CREATED, RESOLVED, STARTED, STOPPED, DISABLED e FAILED](/img/plugin-lifecycle.svg)

| Estado | Quando |
|--------|--------|
| `CREATED` | descritor lido e class loader criado por `loadPlugins()`/`loadPlugin(path)` |
| `DISABLED` | no carregamento, se o id está em `disabled.txt` (ou fora de um `enabled.txt`), ou se `plugin.requires` não aceita a versão do sistema |
| `RESOLVED` | dependências encontradas e ordenadas por `resolvePlugins()` (chamado ao fim do carregamento) |
| `STARTED` | `ArchbasePlugin.start()` executou sem exceção |
| `STOPPED` | `ArchbasePlugin.stop()` executou |
| `FAILED` | `start()` lançou exceção durante `startPlugins()` (a causa fica em `PluginWrapper.getFailedException()`) |

Comportamentos que valem saber:

- **Uma dependência quebrada bloqueia todos.** Se a resolução encontra dependência ausente, cíclica ou de versão errada,
  ela lança exceção antes de mover qualquer plugin para `RESOLVED`. Em `loadPlugins()` essa exceção só vai para o log
  (ERROR) — e nenhum plugin inicia. Em `loadPlugin(path)` ela é propagada.
- `startPlugins()` inicia os resolvidos em ordem de dependência e **pula os `DISABLED`**. `startPlugin(id)` inicia
  antes as dependências obrigatórias e, se o plugin estiver `DISABLED`, o habilita primeiro. Ao contrário de
  `startPlugins()`, uma exceção em `start()` chamada por `startPlugin(id)` é propagada, sem marcar `FAILED`.
- `stopPlugins()` para na ordem inversa da partida; `stopPlugin(id)` e `unloadPlugin(id)` param/descarregam antes os
  plugins que dependem dele. `unloadPlugin` também fecha o class loader.
- `deletePlugin(id)` para, descarrega, chama `ArchbasePlugin.delete()` e apaga o arquivo ou a pasta do plugin.
- Só plugins `STARTED` contribuem extensões.

---

## Criando um plugin

### Classe do plugin

A classe precisa ser pública, concreta, estender `ArchbasePlugin` e ter um construtor público que recebe
`PluginWrapper` — é esse construtor que o `DefaultArchbasePluginFactory` chama. `ArchbasePlugin` já expõe um logger
SLF4J protegido, `log`.

```java
package br.com.meu.plugin;

import br.com.archbase.plugin.manager.ArchbasePlugin;
import br.com.archbase.plugin.manager.PluginWrapper;

public class MeuPlugin extends ArchbasePlugin {

    public MeuPlugin(PluginWrapper wrapper) {
        super(wrapper);
    }

    @Override
    public void start() {
        log.info("MeuPlugin iniciado");
    }

    @Override
    public void stop() {
        log.info("MeuPlugin parado");
    }

    @Override
    public void delete() {
        log.info("MeuPlugin excluído");   // chamado por deletePlugin(id), antes de apagar o arquivo
    }
}
```

### Descritor

O `DefaultArchbasePluginManager` procura primeiro um `plugin.properties` e, se não achar, o `META-INF/MANIFEST.MF`.
Só `id` e `version` são obrigatórios.

```properties
# plugin.properties
plugin.id=meu-plugin
plugin.version=1.0.0
plugin.class=br.com.meu.plugin.MeuPlugin
plugin.description=Meu plugin de exemplo
plugin.provider=Minha Empresa
plugin.license=MIT
# versão do sistema exigida (expressão SemVer; padrão *)
plugin.requires=>=2.0.0
# dependências separadas por vírgula: id[@expressão]; id terminado em ? é opcional
plugin.dependencies=outro-plugin@>=1.0.0 & <2.0.0, plugin-opcional?
```

No manifesto, as mesmas chaves são `Plugin-Id`, `Plugin-Version`, `Plugin-Class`, `Plugin-Description`,
`Plugin-Provider`, `Plugin-License`, `Plugin-Requires` e `Plugin-Dependencies`.

### Empacotamento

Na pasta de plugins, cada plugin pode ser:

- uma **pasta** com `classes/` e, opcionalmente, `lib/` (jars de terceiros);
- um **`.zip`** com essa mesma estrutura — é descompactado numa pasta de mesmo nome ao lado (de novo, se o zip for mais novo);
- um **`.jar`** — o class loader recebe só o próprio jar, então dependências de terceiros precisam estar dentro dele.

Pastas e arquivos ocultos são ignorados.

---

## Versões e dependências

As expressões de `plugin.requires` e da parte `@...` de `plugin.dependencies` são do `archbase-semver-implementation`:

| Expressão | Equivale a |
|-----------|-----------|
| `1.2.3` | exatamente `1.2.3` (em dependência); em `plugin.requires`, ver abaixo |
| `>=1.0.0 & <2.0.0` | intervalo — o "e" é `&` (espaço sozinho não combina condições) |
| `~1.5` | `>=1.5.0 & <1.6.0` |
| `^0.2.3` | `>=0.2.3 & <0.3.0` |
| `1.*` ou `1` | `>=1.0.0 & <2.0.0` |
| `1.0-2.0` | `>=1.0.0 & <=2.0.0` |
| `~1.3 \| (1.4.* & !=1.4.5)` | "ou" com `\|`, parênteses e `!=` |

Sem `@`, a dependência aceita qualquer versão (`*`).

**Versão do sistema.** `plugin.requires` é comparado com `pluginManager.getSystemVersion()`. O padrão é `0.0.0`, que
**desliga a verificação**: todo plugin passa. Defina a versão com `setSystemVersion("2.3.0")` antes de `loadPlugins()`.
Um `requires` com versão exata (`2.0.0`) é reescrito como `>=2.0.0`, a menos que você chame
`setExactVersionAllowed(true)` no `AbstractArchbasePluginManager`. Plugin que não passa vira `DISABLED`, com WARN no log.

---

## Pontos de extensão e extensões

```java
// na aplicação (ou em um plugin que outros estendem)
package br.com.minhaapp.extension;

import br.com.archbase.plugin.manager.ExtensionPoint;

public interface NotificacaoExtensionPoint extends ExtensionPoint {
    void enviar(String mensagem, String destinatario);
}
```

```java
// no plugin
package br.com.meu.plugin.extension;

import br.com.archbase.plugin.manager.Extension;
import br.com.minhaapp.extension.NotificacaoExtensionPoint;

@Extension(ordinal = 1)
public class EmailNotificacao implements NotificacaoExtensionPoint {

    @Override
    public void enviar(String mensagem, String destinatario) {
        // envio por e-mail
    }
}
```

| Atributo de `@Extension` | Efeito |
|--------------------------|--------|
| `ordinal` (padrão 0) | ordem na lista devolvida por `getExtensions`: **crescente** — o menor ordinal vem primeiro |
| `points` | declara explicitamente os pontos de extensão implementados |
| `plugins` | ids de plugins opcionais exigidos pela extensão: ela só é carregada se todos estiverem `STARTED` |

### Índice de extensões (annotation processing)

As extensões não são descobertas por varredura: o `ExtensionAnnotationProcessor` gera, na compilação do plugin, o
arquivo `META-INF/extensions.idx`, e o gerenciador lê esse índice. O processador está registrado em
`META-INF/services` do jar do módulo, **mas desde o JDK 23 o `javac` não executa processadores encontrados só no
classpath**. No Java 25, declare-o explicitamente no build do plugin:

```xml
<plugin>
    <groupId>org.apache.maven.plugins</groupId>
    <artifactId>maven-compiler-plugin</artifactId>
    <configuration>
        <annotationProcessorPaths>
            <path>
                <groupId>br.com.archbase</groupId>
                <artifactId>archbase-plugin-manager</artifactId>
                <version>4.0.0</version>
            </path>
        </annotationProcessorPaths>
    </configuration>
</plugin>
```

Se `getExtensions` voltar vazio, confira primeiro se o `extensions.idx` está dentro do plugin empacotado.

### Recuperando extensões

```java
// de todos os plugins STARTED e do classpath da aplicação
List<NotificacaoExtensionPoint> todas = pluginManager.getExtensions(NotificacaoExtensionPoint.class);

// só de um plugin
List<NotificacaoExtensionPoint> doPlugin =
        pluginManager.getExtensions(NotificacaoExtensionPoint.class, "notificacao-email-plugin");
```

Com o `DefaultArchbaseExtensionFactory` (padrão), **cada chamada cria instâncias novas** pelo construtor sem argumentos.
Para reaproveitar instâncias, sobrescreva `createExtensionFactory()` devolvendo um `SingletonArchbaseExtensionFactory`.

---

## Usando o gerenciador

### Aplicação Java

```java
ArchbasePluginManager pluginManager = new DefaultArchbasePluginManager(Paths.get("plugins"));
pluginManager.setSystemVersion("2.0.0");   // opcional; sem isso, plugin.requires não é conferido
pluginManager.loadPlugins();
pluginManager.startPlugins();

pluginManager.getPlugins().forEach(p ->
        System.out.printf("%s %s %s%n", p.getPluginId(), p.getDescriptor().getVersion(), p.getPluginState()));

// ...
pluginManager.stopPlugins();
```

Sem argumentos, o construtor usa a propriedade de sistema `archbase.pluginsDir` (lista separada por vírgulas) ou, na
falta dela, `plugins` (modo DEPLOYMENT) / `../plugins` (modo DEVELOPMENT). A classe não é thread-safe.

### Aplicação Spring

`SpringArchbasePluginManager` estende `DefaultArchbasePluginManager` e, no `@PostConstruct`, executa
`loadPlugins()`, `startPlugins()` e registra cada extensão (da aplicação e dos plugins iniciados) como **singleton no
contexto**, com o nome da classe — a menos que já exista um bean daquele tipo. As extensões são criadas pelo
`SpringExtensionFactory`, que faz autowiring delas.

```java
import br.com.archbase.plugin.manager.ArchbasePluginManager;
import br.com.archbase.plugin.manager.spring.SpringArchbasePluginManager;

@Configuration
public class PluginConfiguration {

    @Bean
    public ArchbasePluginManager pluginManager() {
        return new SpringArchbasePluginManager(Paths.get("plugins"));
    }
}
```

```java
@Service
public class NotificacaoService {

    private final ArchbasePluginManager pluginManager;

    public NotificacaoService(ArchbasePluginManager pluginManager) {
        this.pluginManager = pluginManager;
    }

    public void notificar(String mensagem, String destinatario) {
        for (NotificacaoExtensionPoint ext : pluginManager.getExtensions(NotificacaoExtensionPoint.class)) {
            ext.enviar(mensagem, destinatario);
        }
    }
}
```

`setSystemVersion` precisa ser chamado antes do `@PostConstruct` — por exemplo, no método `@Bean`, antes do `return`.
Um plugin que precise do próprio contexto Spring estende `SpringPlugin` e implementa `createApplicationContext()`; o
`stop()` padrão fecha esse contexto.

### Carga assíncrona

`DefaultAsyncArchbasePluginManager` implementa `AsyncPluginManager`, com `loadPluginsAsync()` e
`startPluginsAsync()` (ambos devolvem `CompletionStage<Void>`).

---

## Modos de execução

| | `DEPLOYMENT` (padrão) | `DEVELOPMENT` |
|--|------------------------|---------------|
| Pasta padrão | `plugins` | `../plugins` |
| O que é plugin | pastas, `.zip` e `.jar` | subpastas (o projeto de cada plugin) e `.zip` |
| Classpath do plugin | `classes/` + `lib/*.jar` | `target/classes` + `target/lib` (Maven; também reconhece Gradle, Kotlin e IntelliJ) |
| Extra | — | `LoggingPluginStateListener` registra as transições |

O modo vem da propriedade de sistema `archbase.plugin.mode` (`development`/`dev` ou `deployment`/`prod`); não há
setter. Para fixá-lo por código, sobrescreva `getRuntimeMode()`. Nenhum dos modos observa a pasta: não há recarga
automática quando um arquivo muda.

---

## Habilitar e desabilitar plugins

Na pasta de plugins (ou na pasta indicada por `archbase.pluginsConfigDir`):

- `enabled.txt` — se existir e não estiver vazio, só os ids listados são carregados como ativos;
- `disabled.txt` — os ids listados ficam `DISABLED`.

Um id por linha; linhas iniciadas por `#` são comentários. `disablePlugin(id)` e `enablePlugin(id)` regravam esses
arquivos.

---

## Eventos de estado

```java
import br.com.archbase.plugin.manager.PluginStateEvent;
import br.com.archbase.plugin.manager.PluginStateListener;

public class RegistroDeEstados implements PluginStateListener {

    @Override
    public void pluginStateChanged(PluginStateEvent event) {
        System.out.printf("%s: %s -> %s%n",
                event.getPlugin().getPluginId(), event.getOldState(), event.getPluginState());
    }
}

pluginManager.addPluginStateListener(new RegistroDeEstados());
```

Os eventos são disparados de forma síncrona, na thread que fez a transição.

---

## Propriedades de sistema

| Propriedade (`-D`) | Padrão | Efeito |
|--------------------|--------|--------|
| `archbase.pluginsDir` | `plugins` (ou `../plugins` em DEVELOPMENT) | pastas de plugins, separadas por vírgula; usada só pelos construtores sem caminho |
| `archbase.plugin.mode` | `deployment` | modo de execução |
| `archbase.pluginsConfigDir` | primeira pasta de plugins | onde ficam `enabled.txt` e `disabled.txt` |

---

## Referência da API (`ArchbasePluginManager`)

```java
// carga e ciclo de vida
void loadPlugins();
String loadPlugin(Path pluginPath);          // devolve o id
void startPlugins();
PluginState startPlugin(String pluginId);
void stopPlugins();
PluginState stopPlugin(String pluginId);
void unloadPlugins();
boolean unloadPlugin(String pluginId);
boolean enablePlugin(String pluginId);
boolean disablePlugin(String pluginId);
boolean deletePlugin(String pluginId);

// consulta
List<PluginWrapper> getPlugins();
List<PluginWrapper> getPlugins(PluginState state);
List<PluginWrapper> getResolvedPlugins();
List<PluginWrapper> getUnresolvedPlugins();
List<PluginWrapper> getStartedPlugins();
PluginWrapper getPlugin(String pluginId);
PluginWrapper whichPlugin(Class<?> clazz);
ClassLoader getPluginClassLoader(String pluginId);

// extensões
<T> List<T> getExtensions(Class<T> type);
<T> List<T> getExtensions(Class<T> type, String pluginId);
List<Object> getExtensions(String pluginId);
<T> List<Class<? extends T>> getExtensionClasses(Class<T> type);
Set<String> getExtensionClassNames(String pluginId);

// ambiente
RuntimeMode getRuntimeMode();
String getSystemVersion();
void setSystemVersion(String version);
List<Path> getPluginsRoots();
void addPluginStateListener(PluginStateListener listener);
void removePluginStateListener(PluginStateListener listener);
```

Para trocar um componente (descritor, repositório, class loader, fábrica de extensões), estenda
`DefaultArchbasePluginManager` e sobrescreva o método `create...` correspondente (`createPluginDescriptorFinder()`,
`createPluginRepository()`, `createPluginLoader()`, `createExtensionFactory()` etc.).

O pacote `br.com.archbase.plugin.manager.update` (`UpdateManager`, lendo `repositories.json`) permite baixar e
atualizar plugins a partir de repositórios remotos.

---

## Boas práticas

| Prática | Por quê |
|---------|---------|
| Defina `setSystemVersion` | sem ela, `plugin.requires` nunca é conferido |
| Use `&` nos intervalos | `>=1.0.0 <2.0.0` não é uma expressão válida |
| Declare o annotation processor no build do plugin | no Java 25 ele não roda sozinho, e sem `extensions.idx` não há extensões |
| Ordinal menor = primeiro | a ordenação é crescente |
| Verifique o log após `loadPlugins()` | falha de resolução só aparece lá, e impede todos os plugins de iniciar |
| Não guarde estado em extensões | sem fábrica singleton, cada `getExtensions` cria instâncias novas |

---

## Próximos passos

- [archbase-security](/docs/modulos/security) - Segurança e autenticação
- [Event-Driven](/docs/modulos/event-driven) - CQRS e Event Bus
