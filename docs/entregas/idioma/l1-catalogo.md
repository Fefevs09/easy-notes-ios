# L1 — Catálogo de strings (pt-BR / en)

## Tabela

- **Arquivo:** `Easy Notes/AppStrings.xcstrings`
- **Nome da tabela:** `AppStrings` (não é `Localizable`)
- **Motivo:** Com `Localizable.xcstrings`, o SwiftUI resolve `Text("literal")` automaticamente no idioma do sistema. O requisito do L1 é **manter a UI idêntica** ao comportamento atual (português hardcoded) em Macs pt e en até o L2. A tabela `AppStrings` só é usada quando o código passa `table: "AppStrings"`.

## Contagens (geradas)

Regenerar números exatos:

```bash
python3 scripts/l10n-inventory.py --summary
python3 scripts/l10n-generate-catalog.py
```

Última geração neste branch:

| Métrica | Valor |
|--------|------:|
| Chaves distintas no catálogo | 332 |
| Chaves com interpolação (formato) | 41 |
| Entradas com variação plural | 4 |

## Inventário vs. ~457 (heurística)

O script `scripts/l10n-inventory.py` reconcilia o escopo assim:

| Incluído | Critério |
|----------|----------|
| SwiftUI/AppKit cópia de UI | `Text`, `Button`, `Label`, `.help`, acessibilidade, `TextField`/`Picker`, alertas, painéis, `errorDescription`, `displayName`/`paperName`, rótulos de ordenação, formatos de data em `NotesView`/`NoteListView`, presets de caneta, etc. |

| Excluído | Motivo (exemplos) |
|----------|-------------------|
| `SettingsTab.searchKeywords` | L3 (busca em configurações) |
| `SortOption` / `NoteOrientation` `rawValue` em inglês | Valores internos de persistência |
| `print` / `fatalError` / logs | Não é UI |
| Nomes de entidades Core Data, chaves UserDefaults, nomes de arquivo | Não é UI |
| IDs `preset-1…`, SF Symbols, cores `#RRGGBB` | Técnico / não traduzível na UI |
| Palavras-chave de busca avulsas (`easy notes`, `HH:mm` solto) | L3 / fragmento de formato |

A heurística ~457 costuma contar **ocorrências** (incluindo duplicatas e literais dentro de interpolação) e strings de preview/seed; o inventário L1 deduplica por **chave de catálogo** (literal pt ou chave de formato `%lld` / `%@`), resultando em **~332 chaves** estáveis.

## Regenerar catálogo

```bash
# 1) Auditar strings no código
python3 scripts/l10n-inventory.py --summary
python3 scripts/l10n-inventory.py > /tmp/l10n-inventory.txt

# 2) Atualizar traduções en (se necessário)
#    scripts/l10n-en.json

# 3) Chaves sintéticas (plurais compostos)
#    scripts/l10n-extra-keys.json

# 4) Gerar xcstrings
python3 scripts/l10n-generate-catalog.py
```

## Projeto Xcode

- `developmentRegion = "pt-BR"`
- `knownRegions = ("pt-BR", en, Base)`
- O catálogo fica no grupo sincronizado `Easy Notes/` e entra nos recursos do alvo app.

## Testes

`EasyNotesTests/LocalizationCatalogTests.swift` valida, no bundle compilado do app:

1. Toda chave do catálogo tem valor `en` não vazio (com whitelist para nomes próprios).
2. Paridade de especificadores de formato entre chave (pt) e valor `en`.