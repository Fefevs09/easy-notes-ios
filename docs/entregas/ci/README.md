# CI — testes macOS (GitHub Actions)

Workflow `.github/workflows/tests.yml` executa `xcodebuild test` em runner `macos-26` com Xcode 26.2 (SDK macOS 26.2), alinhado ao `MACOSX_DEPLOYMENT_TARGET` do projeto.

Dispara em pull requests e em push na `main`. Falhas publicam o bundle `.xcresult` e o log bruto como artefatos.