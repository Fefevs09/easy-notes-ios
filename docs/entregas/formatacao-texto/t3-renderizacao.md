# T3 — Renderização de `TextBlock` com formatação

Integra `TextBlockFormatting.attributedText(for:)` em `renderTextBlocks` sem alterar geometria (`CTFramesetter` / `CTFrameDraw`), cartão ou recorte.

## Paridade legada (pixels)

1. Cópia **verbatim** de `renderTextBlocks` do commit `e09391e` vive em `EasyNotesTests/TextBlockRenderingTests.swift` como `renderTextBlocksLegacyBaseline`.
2. Notas com blocos legados (`richTextData == nil`) são desenhadas no mesmo `CGContext` (612×792) com baseline vs. implementação atual.
3. Comparação **pixel a pixel** (componentes RGBA com tolerância 0,0001) do `CGImage` — não usar `bitmapData` bruto, pois o padding por linha do `CGContext` pode conter bytes não inicializados e gerar falsos negativos. Contexto normal (origem inferior-esquerda) e **invertido** (`translate` + `scaleY: -1`).
4. Caminho PDF: mesma cena rasterizada a **144 dpi** (`scale: 2.0` sobre 72 pt); export real via `NoteViewModel.exportPDF` (sem grade) comparado a PDF gerado no estilo export (página armazenada + baseline).

## Sublinhado e tachado

**Decisão:** não há passo manual após `CTFrameDraw`.

**Verificação:** script de sonda (e `testCTFrameDrawDrawsUnderlineAndStrikethroughWithoutManualPass`) renderiza a mesma string com e sem `.underlineStyle` / `.strikethroughStyle` via `CTFrameDraw` e conta pixels diferentes (> 50). No ambiente de CI/macOS 27.2, Core Text **já pinta** sublinhado e tachado; decorações manuais por `CTRun` ficariam redundantes e arriscariam duplicar traços em fatias futuras.

Testes de aceitação medem presença de tinta na faixa inferior (sublinhado) e na faixa média (tachado) nos caminhos **bitmap direto** e **PDF rasterizado**.

## Verificação

```sh
cd ../easy-notes-t3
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

**Resultado (16/12/2026):** `TEST SUCCEEDED` — **138** testes (`1` ignorado de migração T1), **0** falhas.