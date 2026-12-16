# T1 — Esquema e migração (`TextBlock.richTextData`)

## Contrato

- O modelo **vivo** (`CoreDataStack.makeModel()`) inclui `TextBlock.richTextData` (`Binary`, opcional, sem default). Nenhuma tela ou fluxo lê ou grava esse atributo nesta fatia.
- A entidade `TextBlock` no modelo gerenciado expõe `@NSManaged public var richTextData: Data?`.
- Lojas SQLite criadas com o esquema **anterior** (EditorImage + TextBlock sem `richTextData`, equivalente a `main` em `e09391e`) devem abrir sem `fatalError` e preservar texto, estilo e geometria; `richTextData` migra como `nil`.

## Ordem de migração (`migrateBaseStoreIfNeeded`)

1. **`makeTextBlockSource()`** — congelado: `makeEditorImageModel()` + `addTextBlockEntity(..., includeRichTextData: false)`, com `managedObjectClassName` genérico (igual às outras fontes históricas). **Primeiro** em `supportedSources`.
2. **`makeEditorImageSource()`** — EditorImage, sem TextBlock.
3. Fontes históricas de `makeBaseModel()` (grid, emoji, capa, hierarquia de cadernos), na mesma ordem já existente.

Cada origem compatível migra **direto** para o modelo vivo via `NSMappingModel.inferredMappingModel` (sem encadeamento).

## Release vs. fixture

- Último release GitHub: `v1.0-build.1-preview.1` → commit `29f3830`. Esse tag **não** contém `TextBlock` nem `EditorImageStoreModel`; o `makeModel()` do tag não equivale ao de `main` atual.
- Fixture de aceitação: `EasyNotesTests/Fixtures/TextBlockRelease-e09391e.sqlite`, gerada com `makePreRichTextBlockModel()` (esquema operacional imediatamente anterior a T1 em `origin/main`).

## Verificação

```sh
until mkdir /tmp/easy-notes-xcodebuild.lock 2>/dev/null; do sleep 20; done
DD="$(mktemp -d)"
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild \
  -project 'Easy Notes.xcodeproj' -scheme 'Easy Notes' \
  -destination 'platform=macOS,arch=arm64' \
  -derivedDataPath "$DD" CODE_SIGNING_ALLOWED=NO \
  -parallel-testing-enabled NO test
rmdir /tmp/easy-notes-xcodebuild.lock
```

Resultado esperado: suíte inteira verde (ver contagem no relatório do agente/CI).

Para regenerar o fixture (manual):

```sh
export GENERATE_TEXTBLOCK_FIXTURE=1
xcrun xctest -XCTest 'TextBlockReleaseMigrationTests/testGenerateTextBlockReleaseFixtureIfRequested' \
  '<derived>/Build/Products/Debug/EasyNotesTests.xctest'
```