---
title: Value Objects
sidebar_position: 3
---

# Value Objects (Objetos de Valor)

**Objetos de valor** representam conceitos do domínio definidos **apenas pelos seus valores**, não por uma
identidade.

## Características

1. **Sem identidade própria**: dois objetos com os mesmos valores são iguais
2. **Imutável**: depois de criado, não muda; uma "alteração" cria outro objeto
3. **Autovalidado**: não existe em estado inválido
4. **Substituível**: pode ser trocado por outro com os mesmos valores

## Entidade vs objeto de valor

| Característica | Entidade | Objeto de valor |
|----------------|----------|-----------------|
| Identidade | Tem id | Não tem |
| Igualdade | Mesmo id = mesma entidade | Mesmos valores = mesmo objeto |
| Mutabilidade | Muda de estado | Imutável |
| Exemplos | Cliente, Pedido | CPF, Email, Dinheiro |

## Os tipos do Archbase

Há três famílias de tipos com papel de objeto de valor, **não intercambiáveis**:

| Tipo | Módulo | O que é |
|------|--------|---------|
| `br.com.archbase.ddd.domain.contracts.ValueObject` | `archbase-domain-driven-design-spec` | Interface marcadora (estende `Serializable`) para os seus objetos de valor |
| `br.com.archbase.shared.ddd.valueobject.BaseValueObject` | `archbase-shared-kernel` | Classe abstrata com `validate()` (padrão: sucesso), `isValid()` e `validateOrThrow()` |
| `CPF`, `CNPJ`, `EmailAddress`, `Telefone`, `Endereco` | `archbase-value-objects` | Prontos, `@Embeddable`; implementam `br.com.archbase.valueobject.ValueObject`, outra interface |

O `archbase-shared-kernel` também tem `CPF`, `CNPJ`, `Email` e `PhoneNumber` em `br.com.archbase.shared.kernel.types`:
são tipos antigos, mantidos por compatibilidade, não são `@Embeddable` e não validam o que o nome promete. Para
entidades novas, use os do `archbase-value-objects`.

## Objetos de valor prontos

```xml
<dependency>
    <groupId>br.com.archbase</groupId>
    <artifactId>archbase-value-objects</artifactId>
    <version>4.1.0</version>
</dependency>
```

Nenhum starter traz este módulo.

| Classe | Pacote | Criação | Observação |
|--------|--------|---------|------------|
| `CPF` | `br.com.archbase.valueobject.document` | `CPF.of(s)` (confere dígitos), `new CPF(s)` (só formato) | `numero()` formatado, `numeroLimpo()` vai para o banco |
| `CNPJ` | `br.com.archbase.valueobject.document` | `CNPJ.of(s)`, `new CNPJ(s)` | Aceita o CNPJ alfanumérico |
| `EmailAddress` | `br.com.archbase.valueobject.contact` | `EmailAddress.of(s)` | Guarda em minúsculas; `usuario()`, `dominio()`, `isCorporativo()` |
| `Telefone` | `br.com.archbase.valueobject.contact` | `Telefone.celular(n)`, `Telefone.fixo(n)`, `Telefone.of(n, tipo)` | `formatado()`; o tipo é gravado como ordinal do enum |
| `Endereco` | `br.com.archbase.valueobject.address` | `Endereco.builder()...build()` | Sem validação; `linhaUnica()`, `isCompleto()` |

`new CPF(s)` e `new CNPJ(s)` conferem só o formato; `of(s)` confere também os dígitos verificadores e lança
`IllegalArgumentException` se forem inválidos.

```java
import br.com.archbase.ddd.domain.base.TenantPersistenceEntityBase;
import br.com.archbase.valueobject.address.Endereco;
import br.com.archbase.valueobject.contact.EmailAddress;
import br.com.archbase.valueobject.contact.Telefone;
import br.com.archbase.valueobject.document.CPF;
import jakarta.persistence.*;

@Entity
@Table(name = "CLIENTE")
public class Cliente extends TenantPersistenceEntityBase {

    @Column(name = "NOME")
    private String nome;

    @Embedded
    private CPF cpf;

    @Embedded
    private EmailAddress email;

    @Embedded
    private Telefone telefone;

    @Embedded
    @AttributeOverride(name = "numero", column = @Column(name = "endereco_numero", length = 20))
    private Endereco endereco;

    protected Cliente() {
    }

    public Cliente(String nome, String cpf, String email, String celular, Endereco endereco) {
        this.nome = nome;
        this.cpf = CPF.of(cpf);
        this.email = EmailAddress.of(email);
        this.telefone = Telefone.celular(celular);
        this.endereco = endereco;
    }

    public void alterarEmail(String novoEmail) {
        // objeto de valor é imutável: troca-se o objeto inteiro
        this.email = EmailAddress.of(novoEmail);
    }
}
```

`Telefone` e `Endereco` usam a mesma coluna `numero`: na mesma entidade, um dos dois precisa de
`@AttributeOverride`, como acima.

## Criando o seu objeto de valor

### Com `record`

O jeito mais curto: o `record` já é imutável e tem `equals`/`hashCode` por valor. A validação fica no construtor
compacto.

```java
import br.com.archbase.ddd.domain.annotations.DomainValueObject;
import br.com.archbase.ddd.domain.contracts.ValueObject;

import java.math.BigDecimal;
import java.math.RoundingMode;
import java.util.Currency;
import java.util.Objects;

@DomainValueObject
public record Dinheiro(BigDecimal valor, Currency moeda) implements ValueObject {

    public Dinheiro {
        Objects.requireNonNull(valor, "valor");
        Objects.requireNonNull(moeda, "moeda");
        valor = valor.setScale(2, RoundingMode.HALF_EVEN);
    }

    public static Dinheiro reais(BigDecimal valor) {
        return new Dinheiro(valor, Currency.getInstance("BRL"));
    }

    public static final Dinheiro ZERO_REAIS = reais(BigDecimal.ZERO);

    public Dinheiro somar(Dinheiro outro) {
        exigirMesmaMoeda(outro);
        return new Dinheiro(valor.add(outro.valor), moeda);
    }

    public Dinheiro multiplicar(int quantidade) {
        return new Dinheiro(valor.multiply(BigDecimal.valueOf(quantidade)), moeda);
    }

    public boolean maiorQue(Dinheiro outro) {
        exigirMesmaMoeda(outro);
        return valor.compareTo(outro.valor) > 0;
    }

    private void exigirMesmaMoeda(Dinheiro outro) {
        if (!moeda.equals(outro.moeda)) {
            throw new IllegalArgumentException("Moedas diferentes: " + moeda + " e " + outro.moeda);
        }
    }
}
```

`@DomainValueObject` é documentação (estereótipo); não muda comportamento.

### Com `BaseValueObject`

Para validar com mensagens acumuladas, estenda `BaseValueObject` (`archbase-shared-kernel`, que chega pelo
`archbase-validation`) e use o `BusinessRuleValidator`:

```java
import br.com.archbase.shared.ddd.validation.BusinessRuleValidator;
import br.com.archbase.shared.ddd.validation.ValidationResult;
import br.com.archbase.shared.ddd.valueobject.BaseValueObject;

import java.util.Objects;

public final class CodigoProduto extends BaseValueObject {

    private final String valor;

    public CodigoProduto(String valor) {
        this.valor = valor == null ? null : valor.trim().toUpperCase();
        validateOrThrow();   // BusinessRuleValidator.ValidationException com a lista de erros
    }

    @Override
    public ValidationResult validate() {
        return BusinessRuleValidator.create()
            .rule(valor != null && !valor.isEmpty(), "Código é obrigatório")
            .rule(valor == null || valor.matches("[A-Z]{3}-\\d{4}"), "Formato esperado: AAA-9999")
            .validate();
    }

    public String valor() {
        return valor;
    }

    @Override
    public boolean equals(Object o) {
        return o instanceof CodigoProduto outro && Objects.equals(valor, outro.valor);
    }

    @Override
    public int hashCode() {
        return Objects.hashCode(valor);
    }

    @Override
    public String toString() {
        return valor;
    }
}
```

As condições de `rule(...)` são avaliadas na hora da chamada, por isso as regras acima toleram `valor` nulo. O
`ValidationResult` deste pacote **não** é o `br.com.archbase.ddd.domain.contracts.ValidationResult` que
`DomainEntityBase.validate()` devolve.

### Persistindo

Um objeto de valor próprio vai para o banco como `@Embeddable` (com construtor sem argumentos para o JPA) ou com um
`AttributeConverter`. Para o `CodigoProduto` acima, um conversor basta:

```java
@Converter(autoApply = true)
public class CodigoProdutoConverter implements AttributeConverter<CodigoProduto, String> {
    @Override
    public String convertToDatabaseColumn(CodigoProduto codigo) {
        return codigo == null ? null : codigo.valor();
    }

    @Override
    public CodigoProduto convertToEntityAttribute(String valor) {
        return valor == null ? null : new CodigoProduto(valor);
    }
}
```

## Quando criar um objeto de valor?

:::tip Use objeto de valor para
- Conceitos que não precisam de identidade
- Valores que se repetem entre entidades (documento, contato, endereço)
- Tipos primitivos que precisam de validação (`String` de CPF, `String` de e-mail)
- Quantidades, medidas, valores monetários
:::

## Anti-padrões

:::danger Evite
- Objetos de valor sem comportamento (só um invólucro de `String`)
- Setters ou campos mutáveis
- Objetos de valor com id
- Expor a representação interna sem necessidade
:::

## Próximos passos

- [Agregados](/docs/conceitos/aggregates) - Agrupando entidades e objetos de valor
- [Módulo archbase-value-objects](/docs/modulos/value-objects) - Referência completa
