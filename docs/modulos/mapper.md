---
title: archbase-mapper
sidebar_position: 11
---

# archbase-mapper

Contrato `ArchbaseMapper<S, T>` para conversão entre entidade (origem) e DTO (destino), com métodos `default` para
listas, conjuntos, coleções e páginas do Spring Data. **Não faz o mapeamento em si**: a aplicação implementa `toDto` e
`toEntity`, à mão ou com MapStruct.

## Instalação

Nenhum starter do Archbase traz este módulo; declare-o:

```xml
<dependency>
    <groupId>br.com.archbase</groupId>
    <artifactId>archbase-mapper</artifactId>
    <version>4.0.0</version>
</dependency>
```

| Dependência | Escopo | Observação |
|---|---|---|
| `spring-boot-starter`, `spring-data-commons` | compile | `Page`, `PageImpl`, `Pageable` |
| `mapstruct` 1.5.5.Final | `optional` | Não chega à aplicação: declare `mapstruct` e o `mapstruct-processor` no seu pom |
| `modelmapper` | `optional` | Nenhuma classe do módulo o usa |

## Configuração

Não há propriedades: `archbase.mapper.enabled` e `archbase.mapper.strict-mapping` não existem.

`ArchbaseMapperAutoConfiguration` está registrada no `AutoConfiguration.imports`, sem condição, e registra só um bean
`MapperConfiguration` vazio (`@ConditionalOnMissingBean`). Não procura mappers, não integra ModelMapper e não existe
`ModelMapperArchbaseMapper`. Os mappers da aplicação entram no contexto pelos meios normais (`@Component`, ou
`@Mapper(componentModel = "spring")` do MapStruct).

## A interface

`br.com.archbase.mapper.ArchbaseMapper<S, T>`: `S` é a origem (entidade), `T` o destino (DTO).

| Método | |
|---|---|
| `T toDto(S source)` | abstrato |
| `S toEntity(T dto)` | abstrato |
| `toDtoList(List<S>)`, `toEntityList(List<T>)` | `List` |
| `toDtoSet(Set<S>)`, `toEntitySet(Set<T>)` | `Set` |
| `toDtoCollection(Collection<S>)`, `toEntityCollection(Collection<T>)` | `List` |
| `toDtoPage(Page<S>)` | `PageImpl` com o mesmo `Pageable` e total da página de origem |
| `toEntityPage(Page<T>, Pageable)` | `PageImpl` com o `Pageable` informado |
| `updateFromDto(T dto, S entity)` | `null` se `dto` é `null`; senão `toEntity(dto)` — veja limitações |
| `createDto()`, `createEntity()` | Instância nova pelo construtor sem argumentos, via `getTargetClass()` / `getSourceClass()` |

`br.com.archbase.mapper.exception.MappingException` é uma `RuntimeException` para a aplicação sinalizar erro de
mapeamento; o módulo não a lança.

## Implementação manual

```java
import br.com.archbase.mapper.ArchbaseMapper;
import org.springframework.stereotype.Component;

@Component
public class ClienteMapper implements ArchbaseMapper<Cliente, ClienteDto> {

    @Override
    public ClienteDto toDto(Cliente source) {
        return new ClienteDto(source.getId(), source.getNome(), source.getEmail());
    }

    @Override
    public Cliente toEntity(ClienteDto dto) {
        return new Cliente(dto.nome(), dto.email());
    }
}
```

```java
@Service
public class ClienteService {

    private final ClienteRepository repository;
    private final ClienteMapper mapper;

    public ClienteService(ClienteRepository repository, ClienteMapper mapper) {
        this.repository = repository;
        this.mapper = mapper;
    }

    public Page<ClienteDto> listar(Pageable pageable) {
        return mapper.toDtoPage(repository.findAll(pageable));
    }
}
```

## Com MapStruct

Declare as dependências (o módulo não as repassa):

```xml
<dependency>
    <groupId>org.mapstruct</groupId>
    <artifactId>mapstruct</artifactId>
    <version>1.5.5.Final</version>
</dependency>
```

e o `mapstruct-processor` nos `annotationProcessorPaths` do `maven-compiler-plugin` (junto com o Lombok, se usar).

```java
import br.com.archbase.mapper.ArchbaseMapper;
import org.mapstruct.Mapper;
import org.mapstruct.Mapping;
import org.mapstruct.MappingTarget;

@Mapper(componentModel = "spring")
public interface ProdutoMapper extends ArchbaseMapper<Produto, ProdutoDto> {

    @Override
    @Mapping(target = "categoria", source = "categoria.nome")
    ProdutoDto toDto(Produto source);

    @Override
    @Mapping(target = "categoria", ignore = true)
    Produto toEntity(ProdutoDto dto);

    @Mapping(target = "id", ignore = true)
    @Mapping(target = "categoria", ignore = true)
    void atualizar(ProdutoDto dto, @MappingTarget Produto entity);
}
```

O MapStruct gera `toDto` e `toEntity`; os métodos `default` (listas, páginas) são herdados.

## Limitações

- **`updateFromDto` ignora a entidade recebida** e devolve `toEntity(dto)`, um objeto novo. Para atualizar uma entidade
  gerenciada, use um método com `@MappingTarget` (como `atualizar` acima) ou sobrescreva `updateFromDto`.
- `getTargetClass()` / `getSourceClass()` resolvem `S` e `T` na hierarquia inteira, inclusive na implementação gerada
  pelo MapStruct; `createDto()`/`createEntity()` exigem construtor sem argumentos.
- Os métodos de coleção não tratam `null`: lista nula lança `NullPointerException`.

## Testes

```java
class ClienteMapperTest {

    private final ClienteMapper mapper = new ClienteMapper();

    @Test
    void mapeiaParaDto() {
        Cliente cliente = new Cliente("João Silva", "joao@email.com");

        ClienteDto dto = mapper.toDto(cliente);

        assertThat(dto.nome()).isEqualTo("João Silva");
        assertThat(dto.email()).isEqualTo("joao@email.com");
    }
}
```

Para um mapper gerado pelo MapStruct, use `Mappers.getMapper(ProdutoMapper.class)` (sem Spring) ou injete-o num
`@SpringBootTest`.

## Próximos passos

- [MapStruct](https://mapstruct.org/)
- [Criando Repositories](/docs/guias/creating-repositories)
