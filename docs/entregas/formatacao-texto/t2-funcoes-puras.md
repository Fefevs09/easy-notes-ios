# T2 — Funções puras de formatação de TextBlock

Slice de infraestrutura: apenas `TextBlockFormatting` e testes; nenhum chamador em UI, ViewModel ou renderização foi alterado.

## Contrato

### `attributedText(text:fontSize:colorHex:richTextData:)`

- **`richTextData` nulo ou RTFD inválido:** retorna a mesma `NSAttributedString` que `renderTextBlocks` monta hoje — `NSFont.systemFont(ofSize: max(8, fontSize), weight: .regular)`, cor via `TextBlockLayout.resolvedTextColor(from:)`, parágrafo com `lineBreakMode = .byWordWrapping` e `alignment = .left`.
- **RTF válido:** decodifica, sanitiza com `defaultSize = max(8, fontSize)` e `defaultColor` da cor do bloco, e retorna o resultado.

### `rtfData(from:)`

Sanitiza (defaults do layout: tamanho 15 pt e `#1C1C1E`) e codifica em `.rtf`.

### `sanitize(_:defaultSize:defaultColor:)`

**Mantém**

| Atributo | Regras |
|----------|--------|
| Fonte | Uma das quatro designs (`FontDesign`: Sistema, Serifada, Monoespaçada, Arredondada); negrito/itálico preservados; tamanho em `TextBlockLayout.fontSizeRange` (**12…36**). |
| `foregroundColor` | Cor do trecho |
| `underlineStyle` / `strikethroughStyle` | Se não zero |
| `paragraphStyle` | Somente `alignment` (esquerda/centro/direita/justificado), `lineHeightMultiple` em **1,0…2,0**, `lineBreakMode = .byWordWrapping` |

**Remove**

Links, anexos, cor de fundo, sombras, kerning, baseline offset e demais chaves de parágrafo/fonte não listadas.

**Fallback**

Família de fonte desconhecida → design **Sistema**; tamanho &lt; 12 → 12; &gt; 36 → 36; `lineHeightMultiple` &gt; 2 → 2,0.

## Verificação

```sh
cd ../easy-notes-t2
DD=$(mktemp -d)
until mkdir /tmp/easy-notes-xcodebuild.lock 2>/dev/null; do sleep 20; done
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild \
  -project 'Easy Notes.xcodeproj' \
  -scheme 'Easy Notes' \
  -destination 'platform=macOS,arch=arm64' \
  -derivedDataPath "$DD" \
  CODE_SIGNING_ALLOWED=NO \
  -parallel-testing-enabled NO \
  test
rmdir /tmp/easy-notes-xcodebuild.lock
```

**Resultado (16/12/2026):** `TEST SUCCEEDED` — **126** testes, **0** falhas (`EasyNotesTests`, incluindo 6 casos em `TextBlockFormattingTests`).