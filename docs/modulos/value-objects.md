---
title: archbase-value-objects
sidebar_position: 10
---

# archbase-value-objects

Cinco objetos de valor brasileiros prontos para usar como `@Embeddable` em entidades JPA: `CPF`, `CNPJ`,
`EmailAddress`, `Telefone` e `Endereco`. É só biblioteca: sem auto-configuração, bean nem propriedade.

## Instalação

Nenhum starter traz este módulo; declare-o:

```xml
<dependency>
    <groupId>br.com.archbase</groupId>
    <artifactId>archbase-value-objects</artifactId>
    <version>3.5.0</version>
</dependency>
```

:::caution Dois conjuntos de tipos com o mesmo nome
O `archbase-shared-kernel` (que chega pelos starters) tem outros `CPF`, `CNPJ`, `Email` e `PhoneNumber`, em
`br.com.archbase.shared.kernel.types`, com outro comportamento — veja [abaixo](#tipos-do-archbase-shared-kernel).
Confira o `import`.
:::

## Tipos

Todos implementam `br.com.archbase.valueobject.ValueObject`, interface própria do módulo (só redeclara
`equals`/`hashCode`). Ela **não** é o `br.com.archbase.ddd.domain.contracts.ValueObject` e não estende `Serializable`.
Os acessores não seguem o padrão JavaBean: `numero()`, não `getNumero()`.

| Classe | Pacote | Colunas (`@Column`) | Criação | Igualdade |
|---|---|---|---|---|
| `CPF` | `br.com.archbase.valueobject.document` | `cpf` (14) | `new CPF(s)`, `CPF.of(s)`, `CPF.ofSemValidacao(s)` | número só com dígitos |
| `CNPJ` | `br.com.archbase.valueobject.document` | `cnpj` (18) | `new CNPJ(s)`, `CNPJ.of(s)`, `CNPJ.ofSemValidacao(s)` | número sem máscara |
| `EmailAddress` | `br.com.archbase.valueobject.contact` | `email` (255) | `new EmailAddress(s)`, `EmailAddress.of(s)`, `EmailAddress.ofSemValidacao(s)` | endereço em minúsculas |
| `Telefone` | `br.com.archbase.valueobject.contact` | `tipo_telefone`, `numero`, `ddd` | construtores, `of(numero, tipo)`, `celular(numero)`, `fixo(numero)` | DDD + número |
| `Endereco` | `br.com.archbase.valueobject.address` | `logradouro`, `numero`, `complemento`, `bairro`, `cidade`, `uf`, `cep`, `pais` | `Endereco.builder()...build()`, `Endereco.deCep(cep)` | todos os campos menos `pais` |

### CPF e CNPJ

```java
import br.com.archbase.valueobject.document.CNPJ;
import br.com.archbase.valueobject.document.CPF;

CPF cpf = CPF.of("529.982.247-25");    // confere os dígitos verificadores
cpf.numero();       // "529.982.247-25"
cpf.numeroLimpo();  // "52998224725" — o que vai para o banco
cpf.valido();       // true

CNPJ alfanumerico = CNPJ.of("12.ABC.345/01DE-35");   // CNPJ alfanumérico é aceito
```

| Chamada | O que confere |
|---|---|
| `new CPF(s)` / `CPF.ofSemValidacao(s)` | Tira a máscara e exige o formato (11 dígitos). **Não** confere dígito verificador |
| `CPF.of(s)` | O formato e os dígitos verificadores; senão, `IllegalArgumentException` |
| `cpf.valido()` | Dígitos verificadores (módulo 11) e recusa sequência repetida (`111.111.111-11`) |

O `CNPJ` segue as mesmas regras, com formato de 12 posições de letra ou dígito seguidas de 2 dígitos: tudo que não é
letra nem dígito é descartado e as letras passam para maiúsculas. O **CNPJ alfanumérico** (emitido pela Receita
Federal desde julho de 2026) é aceito; no cálculo, cada caractere vale o código ASCII menos 48, e o CNPJ numérico
continua igual.

Use `of(...)` para valor que vem do usuário. O construtor só confere o formato.

### EmailAddress

O construtor e `of` aparam, passam para minúsculas e conferem contra
`^[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}$` (não cobre toda a RFC 5322); inválido lança
`IllegalArgumentException`. `ofSemValidacao` só apara e passa para minúsculas.

```java
EmailAddress email = EmailAddress.of("  Usuario@Exemplo.COM ");
email.endereco();      // "usuario@exemplo.com"
email.usuario();       // "usuario"
email.dominio();       // "exemplo.com"
email.isDeDominio("exemplo.com");   // true
email.isCorporativo(); // false para gmail, outlook, hotmail, yahoo, icloud e live
```

É `Comparable`.

### Telefone

```java
import br.com.archbase.valueobject.contact.Telefone;
import br.com.archbase.valueobject.contact.Telefone.TipoTelefone;

Telefone cel = Telefone.celular("(11) 98765-4321");
cel.ddd();             // "11"
cel.formatado();       // "(11) 98765-4321"
cel.numeroCompleto();  // "11987654321"

Telefone fixo = new Telefone("41", "33334444", TipoTelefone.FIXO);
```

- `new Telefone(numero, tipo)`: número com DDD, 10 ou 11 dígitos depois de tirar o que não é dígito.
- `new Telefone(ddd, numero, tipo)`: DDD de 2 dígitos e número de 8 ou 9.
- `tipo` nulo vira `CELULAR`. Tipos: `CELULAR`, `FIXO`, `COMERCIAL`, `RESIDENCIAL`, `RECADO`, `OUTRO`.
- Não confere se o DDD existe. `isCelular()` é verdadeiro se o tipo é `CELULAR` **ou** se o número tem 9 dígitos.
- O campo `tipo` não tem `@Enumerated`: o JPA grava o **ordinal** do enum.

### Endereco

```java
import br.com.archbase.valueobject.address.Endereco;

Endereco e = Endereco.builder()
        .logradouro("Rua das Flores").numero("100").bairro("Centro")
        .cidade("Curitiba").uf("PR").cep("80000-000")
        .build();

e.linhaUnica();   // "Rua das Flores, 100, Centro"
e.cidadeUf();     // "Curitiba-PR"
e.isCompleto();   // logradouro, número, bairro, cidade, UF e CEP preenchidos
```

Sem validação nenhuma: o builder aceita qualquer combinação, inclusive tudo nulo. `pais` vale `"Brasil"` se não
informado. O CEP é gravado como veio.

## Usando em entidades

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

    public Cliente(String cpf, String email, String celular, Endereco endereco) {
        this.cpf = CPF.of(cpf);
        this.email = EmailAddress.of(email);
        this.telefone = Telefone.celular(celular);
        this.endereco = endereco;
    }

    public String dominioDoEmail() {
        return email.dominio();
    }
}
```

`Telefone` e `Endereco` usam a mesma coluna `numero`: na mesma entidade, um dos dois precisa de
`@AttributeOverride`, como acima. O mesmo vale para dois embutidos do mesmo tipo (por exemplo, dois `Telefone`).

Na API, converta para DTO com os campos em texto: os tipos não têm serializador Jackson e os acessores não seguem o padrão JavaBean (veja
[Jackson](/docs/modulos/jackson)). Também não há anotação de Bean Validation própria (`@CPF`, `@CNPJ`): a validação
está nos construtores e fábricas.

## Objeto de valor próprio

Escreva uma classe imutável com `equals`/`hashCode` por valor, `@Embeddable` se for persistida. O
`archbase-shared-kernel` oferece uma base opcional, `br.com.archbase.shared.ddd.valueobject.BaseValueObject`, com
`validate()` (padrão: sucesso), `isValid()` e `validateOrThrow()`; ela não implementa `equals`/`hashCode`:

```java
import br.com.archbase.shared.ddd.validation.ValidationResult;
import br.com.archbase.shared.ddd.valueobject.BaseValueObject;

import java.math.BigDecimal;
import java.util.Objects;

public final class Percentual extends BaseValueObject {

    private final BigDecimal valor;

    public Percentual(BigDecimal valor) {
        this.valor = valor;
        validateOrThrow();   // BusinessRuleValidator.ValidationException se inválido
    }

    @Override
    public ValidationResult validate() {
        if (valor == null || valor.signum() < 0 || valor.compareTo(BigDecimal.valueOf(100)) > 0) {
            return ValidationResult.failure("Percentual fora de 0 a 100");
        }
        return ValidationResult.success();
    }

    @Override
    public boolean equals(Object o) {
        return o instanceof Percentual p && valor.compareTo(p.valor) == 0;
    }

    @Override
    public int hashCode() {
        return Objects.hash(valor.stripTrailingZeros());
    }
}
```

Esse `ValidationResult` (`br.com.archbase.shared.ddd.validation`) não é o `br.com.archbase.ddd.domain.contracts.ValidationResult`.

## Tipos do `archbase-shared-kernel`

`br.com.archbase.shared.kernel.types` tem tipos antigos, mantidos por compatibilidade. Implementam
`br.com.archbase.ddd.domain.contracts.ValueObject`, mas **não** são `@Embeddable` e não têm conversor JPA.

| Tipo | `of(...)` | `instance(...)` |
|---|---|---|
| `CPF` | Confere os dígitos verificadores; inválido lança `IllegalArgumentException` | Só tira `.`, `-` e espaço; **não** confere |
| `CNPJ` | Confere os dígitos verificadores (numérico ou alfanumérico) | Tira a máscara, passa letras para maiúsculas e exige 14 caracteres; **não** confere os dígitos |
| `Email` | Confere o formato | **Não** confere |
| `CreditCard` | Confere Luhn, mês (1 a 12), ano (2 dígitos) e código (3 ou 4 dígitos) | **Não** confere |

Todos têm `isValido()`, que confere sem lançar. `PhoneNumber` aceita dígitos, espaço, `(`, `)`, `-` e `.`, e exige ao
menos um dígito. Para valor que vem de fora, use `of(...)`.

## Atributo cifrado no banco

Para gravar um atributo cifrado, o `archbase-shared-kernel` tem `StringEncryptDecryptConverter` e
`LocalDateEncryptDecryptConverter` (`br.com.archbase.shared.kernel.converters`), usados com `@Convert`:

```java
import br.com.archbase.shared.kernel.converters.StringEncryptDecryptConverter;
import jakarta.persistence.Convert;

@Convert(converter = StringEncryptDecryptConverter.class)
@Column(name = "DOCUMENTO_CIFRADO", length = 512)
private String documento;
```

```properties
# Base64 de 16, 24 ou 32 bytes: openssl rand -base64 32
archbase.shared.crypto.key=${ARCHBASE_SHARED_CRYPTO_KEY}
```

- Com a chave, gravam AES-GCM com IV aleatório por valor e prefixo `v2:`, e leem também o formato anterior. Cada linha
  passa ao formato novo na próxima gravação; não há migração em lote.
- **Sem `archbase.shared.crypto.key`, gravam como antes da 3.5**: AES/CBC com IV zerado e uma chave fixa no
  código-fonte, que qualquer um com o código decifra. É mantido só por compatibilidade, com um aviso no log no
  primeiro uso. Configure a chave.
- Fora do Spring, a chave vem da propriedade de sistema de mesmo nome, da variável `ARCHBASE_SHARED_CRYPTO_KEY` ou do
  construtor que a recebe.
- Trocar a chave deixa ilegível o que foi gravado com a anterior.

O `AttributeEncryptor`, do mesmo pacote, usa outra propriedade (`aes.encryption.key`, texto com 16, 24 ou 32
caracteres) e só vira bean se o pacote entrar na varredura.

## Testes

```java
@Test
void cpfValidoComMascara() {
    CPF cpf = CPF.of("529.982.247-25");
    assertThat(cpf.numeroLimpo()).isEqualTo("52998224725");
}

@Test
void ofRecusaDigitoErrado() {
    assertThatThrownBy(() -> CPF.of("529.982.247-26"))
            .isInstanceOf(IllegalArgumentException.class);
}

@Test
void igualdadePorValor() {
    assertThat(CPF.of("52998224725")).isEqualTo(CPF.of("529.982.247-25"));
}
```

## Próximos passos

- [Criando Entidades](/docs/guias/creating-entities)
- [Conceitos: Value Objects](/docs/conceitos/value-objects)
