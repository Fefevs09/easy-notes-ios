# T1 — Esquema e migração (`TextBlock.richTextData`)

## Contrato

- O modelo **vivo** (`CoreDataStack.makeModel()`) inclui `TextBlock.richTextData` (`Binary`, opcional, sem default). Nenhuma tela ou fluxo lê ou grava esse atributo nesta fatia.
- A entidade `TextBlock` no modelo gerenciado expõe `@NSManaged public var richTextData: Data?`.
- Lojas do **release publicado** (`v1.0-build.1-preview.1` / `29f3830`, base + Stroke + ShapeObject) e do **main pré-T1** (`e09391e`, EditorImage + TextBlock sem `richTextData`) abrem sem `fatalError`, preservam dados conhecidos e chegam com `textBlocks` vazio ou `richTextData == nil`.

## Ordem de migração (`migrateBaseStoreIfNeeded`)

1. **`makeTextBlockSource()`** — congelado: `makeEditorImageModel()` + `addTextBlockEntity(..., includeRichTextData: false)`, com `managedObjectClassName` genérico (igual às outras fontes históricas). **Primeiro** em `supportedSources`.
2. **`makeEditorImageSource()`** — EditorImage, sem TextBlock.
3. Fontes históricas de `makeBaseModel()` (grid, emoji, capa, hierarquia de cadernos), na mesma ordem já existente.

Cada origem compatível migra **direto** para o modelo vivo via `NSMappingModel.inferredMappingModel` (sem encadeamento).

## Fixtures de aceitação

| Arquivo | Representa | Geração |
| --- | --- | --- |
| `EasyNotesTests/Fixtures/Release-v1.0-build.1-preview.1.sqlite` | Release **publicado** (`v1.0-build.1-preview.1` → `29f3830`): caderno, nota (PDF, grade, emoji), traço e forma com valores fixos | Worktree no **tag** + teste descartável `ReleaseFixtureGenerationTests` (não versionado no tag) com `GENERATE_SHIPPED_RELEASE_FIXTURE=1` e `CoreDataStack.makeModel()` daquele commit; checkpoint SQLite |
| `EasyNotesTests/Fixtures/TextBlockRelease-e09391e.sqlite` | `origin/main` imediatamente **antes** de T1 (`e09391e`): EditorImage + TextBlock sem `richTextData` | `TextBlockReleaseMigrationTests` + `makePreRichTextBlockModel()` e `GENERATE_TEXTBLOCK_FIXTURE=1` |

Testes: `testOpensStoreFromShippedReleaseTagWithoutDataLoss` e `testOpensStoreFromCurrentReleaseTextBlockSchemaWithoutDataLoss` copiam cada fixture para temp e abrem via `CoreDataStack.loadSQLiteStore` + modelo vivo.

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

Regenerar fixture pré-T1 (`e09391e`):

```sh
export GENERATE_TEXTBLOCK_FIXTURE=1
xcrun xctest -XCTest 'TextBlockReleaseMigrationTests/testGenerateTextBlockReleaseFixtureIfRequested' \
  '<derived>/Build/Products/Debug/EasyNotesTests.xctest'
```

Regenerar fixture do release publicado (worktree em `v1.0-build.1-preview.1`, arquivo local `ReleaseFixtureGenerationTests.swift` — não commitar no tag):

```sh
export GENERATE_SHIPPED_RELEASE_FIXTURE=1
xcrun xctest -XCTest 'ReleaseFixtureGenerationTests/testGenerateShippedReleaseFixtureIfRequested' \
  '<derived-no-tag>/Build/Products/Debug/EasyNotesTests.xctest'
```