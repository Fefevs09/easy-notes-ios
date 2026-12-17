import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct EditorToolbarView: View {
    @EnvironmentObject var viewModel: NoteViewModel
    @ObservedObject var canvasVM: CanvasViewModel
    @ObservedObject private var settings = AppSettingsStore.shared
    @Binding var isSidebarOpen: Bool
    var onInsertImage: (() -> Void)? = nil
    var onBackToLibrary: (() -> Void)? = nil

    @Environment(\.displayScale) private var displayScale
    @State private var isSizePopoverPresented = false
    @State private var isTextSizePopoverPresented = false
    @State private var isNoteSettingsPresented = false
    @State private var isColorPopoverPresented = false
    @State private var isShapePopoverPresented = false
    @FocusState private var isShapeTriggerFocused: Bool
    @FocusState private var isPenToolFocused: Bool
    @AccessibilityFocusState private var isPenToolAccessibilityFocused: Bool
    @State private var hoveredPresetName: String? = nil

    private var isPenTool: Bool {
        switch canvasVM.activeTool {
        case .fountainPen, .calligraphy, .pencil: true
        default: false
        }
    }

    private var contextualTool: ToolType {
        canvasVM.isDrawingMode ? canvasVM.activeTool : .select
    }

    private var strokeSizeTitle: String {
        canvasVM.activeTool == .eraser ? "Tamanho da borracha" : "Espessura do traço"
    }

    var body: some View {
        VStack(spacing: 0) {
            primaryBar
            contextualBar
        }
        .onChange(of: contextualTool) { _, newTool in
            isSizePopoverPresented = false
            isTextSizePopoverPresented = false
            isColorPopoverPresented = false
            canvasVM.isTextStylePopoverPresented = false
            if newTool != .shape {
                isShapePopoverPresented = false
            }
        }
        .onChange(of: viewModel.selectedNote?.id) { _, _ in
            isSizePopoverPresented = false
            isTextSizePopoverPresented = false
            isColorPopoverPresented = false
            isNoteSettingsPresented = false
            isShapePopoverPresented = false
            canvasVM.isTextStylePopoverPresented = false
        }
        .onChange(of: isTextSizePopoverPresented) { _, presented in
            syncTextStylePopoverState(colorOpen: isColorPopoverPresented, textSizeOpen: presented)
        }
        .onChange(of: isColorPopoverPresented) { _, presented in
            syncTextStylePopoverState(colorOpen: presented, textSizeOpen: isTextSizePopoverPresented)
        }
    }

    private var primaryBar: some View {
        let canUndo = viewModel.drawnObjectCount(for: viewModel.selectedNote) > 0

        return HStack(spacing: 6) {
            Button {
                canvasVM.commitActiveTextEdits()
                canvasVM.clearSelection()
                if let onBackToLibrary {
                    onBackToLibrary()
                } else {
                    viewModel.selectedNote = nil
                }
            } label: {
                primaryLabel("Biblioteca", icon: "arrow.left")
            }
            .buttonStyle(.plain)

            separator

            primaryTool("Seleção", icon: "cursorarrow", isSelected: contextualTool == .select) {
                isShapePopoverPresented = false
                if !canvasVM.isDrawingMode || canvasVM.activeTool != .select {
                    canvasVM.selectTool(.select)
                }
            }

            primaryTool("Caneta", icon: "pencil.tip", isSelected: canvasVM.isDrawingMode && isPenTool) {
                isShapePopoverPresented = false
                if !canvasVM.isDrawingMode || !isPenTool {
                    canvasVM.selectTool(isPenTool ? canvasVM.activeTool : .fountainPen)
                }
            }
            .focusable()
            .focused($isPenToolFocused)
            .accessibilityFocused($isPenToolAccessibilityFocused)
            .tutorialAnchor(.editorTools) {
                isPenToolFocused = true
                isPenToolAccessibilityFocused = true
            }

            primaryTool("Marca-texto", icon: "highlighter", isSelected: contextualTool == .highlighter) {
                isShapePopoverPresented = false
                if contextualTool != .highlighter {
                    canvasVM.selectTool(.highlighter)
                }
            }

            primaryTool("Borracha", icon: "eraser", isSelected: contextualTool == .eraser) {
                isShapePopoverPresented = false
                if contextualTool != .eraser {
                    canvasVM.selectTool(.eraser)
                }
            }

            shapePickerButton

            primaryTool("Texto", icon: "textformat", isSelected: contextualTool == .textBox) {
                isShapePopoverPresented = false
                if contextualTool != .textBox {
                    canvasVM.selectTool(.textBox)
                }
            }
            .accessibilityLabel("Texto")
            .help("Adicionar ou editar bloco de texto")

            if let onInsertImage {
                Button(action: onInsertImage) {
                    iconLabel("photo", color: PixelTheme.inkSecondary)
                }
                .buttonStyle(.plain)
                .keyboardShortcut("i", modifiers: [.command, .shift])
                .accessibilityLabel("Inserir imagem")
                .help("Inserir imagem PNG ou JPEG (⇧⌘I)")
            }
            separator

            Button {
                canvasVM.commitActiveTextEdits()
                canvasVM.clearSelection()
                viewModel.undoLastObject()
            } label: {
                iconLabel("arrow.uturn.backward", color: canUndo ? PixelTheme.inkSecondary : PixelTheme.muted.opacity(0.5))
            }
            .buttonStyle(.plain)
            .disabled(!canUndo)
            .accessibilityLabel("Desfazer último objeto")
            .help("Desfazer último objeto")

            Spacer()

            Button {
                withAnimation {
                    isSidebarOpen.toggle()
                }
            } label: {
                iconLabel(
                    isSidebarOpen ? "sidebar.squares.left" : "sidebar.left",
                    color: isSidebarOpen ? PixelTheme.accent : PixelTheme.inkSecondary
                )
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isSidebarOpen ? "Ocultar painel lateral" : "Mostrar painel lateral")
            .help(isSidebarOpen ? "Ocultar painel lateral" : "Mostrar painel lateral")

            noteSettingsButton
            optionsMenu
        }
        .modifier(ToolbarRow(height: 46, fill: PixelTheme.paper, hairline: 1 / displayScale))
    }

    private var shapePickerButton: some View {
        ShapePickerTriggerButton(
            activeShape: canvasVM.activeShapeKind,
            isActive: contextualTool == .shape,
            isOpen: isShapePopoverPresented,
            isFocused: $isShapeTriggerFocused
        ) {
            let willOpen = !isShapePopoverPresented
            if willOpen {
                isColorPopoverPresented = false
                isSizePopoverPresented = false
                isTextSizePopoverPresented = false
                isNoteSettingsPresented = false
            }
            isShapePopoverPresented = willOpen
        }
        .popover(isPresented: $isShapePopoverPresented, arrowEdge: .bottom) {
            ShapePickerPopoverView(
                activeShape: canvasVM.activeShapeKind,
                isShapeToolActive: contextualTool == .shape,
                onSelect: { kind, restoreFocus in
                    canvasVM.selectShape(kind)
                    closeShapePopover(restoreFocus: restoreFocus)
                },
                onCancel: {
                    closeShapePopover(restoreFocus: true)
                }
            )
            .presentationBackground(PixelTheme.paper)
        }
    }

    private func closeShapePopover(restoreFocus: Bool) {
        isShapePopoverPresented = false
        guard restoreFocus else { return }
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                isShapeTriggerFocused = true
            }
        }
    }

    private var noteSettingsButton: some View {
        Button {
            isShapePopoverPresented = false
            isColorPopoverPresented = false
            isSizePopoverPresented = false
            isTextSizePopoverPresented = false
            isNoteSettingsPresented.toggle()
        } label: {
            iconLabel("gearshape", color: isNoteSettingsPresented ? PixelTheme.accent : PixelTheme.inkSecondary)
        }
        .buttonStyle(.plain)
        .disabled(viewModel.selectedNote == nil)
        .accessibilityLabel("Configurações da nota")
        .help("Configurações da nota")
        .popover(isPresented: $isNoteSettingsPresented, arrowEdge: .top) {
            if let note = viewModel.selectedNote {
                NoteSettingsPopover(note: note, selectColor: { color in
                    guard viewModel.selectedNote === note else { return }
                    viewModel.setGridColor(color, for: note)
                }) { style in
                    guard viewModel.selectedNote === note,
                          style != (GridStyle(rawValue: note.gridStyle) ?? .none) else { return }
                    viewModel.setGridStyle(style, for: note)
                }
            }
        }
    }

    private var optionsMenu: some View {
        Menu {
            Button("Ferramentas rápidas") {
                canvasVM.openQuickToolsMenu()
            }
            .disabled(viewModel.selectedNote == nil)

            Divider()

            Button("Exportar como PDF", action: exportPDF)
                .disabled(viewModel.selectedNote == nil)
        } label: {
            iconLabel("ellipsis")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("Mais opções")
        .help("Mais opções")
    }

    private var contextualBar: some View {
        HStack(spacing: 10) {
            switch contextualTool {
            case .fountainPen, .calligraphy, .pencil:
                Text("CANETA").studioSectionHeader().fixedSize()
                penOptions
                separator
                colorOptions
                separator
                sizeOptions("Espessura")
                Spacer(minLength: 0)
                hint("Escreva do seu jeito")

            case .highlighter:
                Text("MARCA-TEXTO").studioSectionHeader().fixedSize()
                colorOptions
                separator
                sizeOptions("Espessura")
                separator
                HStack(spacing: 6) {
                    optionLabel("Opacidade")
                    Text("\(Int(CanvasViewModel.highlighterOpacity * 100))%")
                        .monospacedDigit()
                        .modifier(OptionPill())
                        .fixedSize()
                }
                Spacer(minLength: 0)
                hint("Anote e destaque sem alterar o original")

            case .eraser:
                Text("BORRACHA").studioSectionHeader().fixedSize()
                sizeOptions("Tamanho")
                Spacer(minLength: 0)
                hint("Apague traços livres")

            case .shape:
                Text("FORMAS").studioSectionHeader().fixedSize()
                colorOptions
                separator
                sizeOptions("Espessura")
                separator
                segmentButton("Preencher", isSelected: canvasVM.shapeFillEnabled) {
                    canvasVM.shapeFillEnabled.toggle()
                }
                segmentButton("Selecionar objetos", isSelected: false) {
                    canvasVM.selectTool(.select)
                }
                .accessibilityLabel("Selecionar objetos")
                .help("Selecionar e mover anotações, imagens e formas")
                Spacer(minLength: 0)

            case .textBox:
                Text("TEXTO").studioSectionHeader().fixedSize()
                colorOptions
                separator
                textFontSizeOptions
                Spacer(minLength: 0)
                hint("Clique na página para adicionar ou editar um bloco de texto")

            case .select:
                Text("SELEÇÃO").studioSectionHeader().fixedSize()
                selectionOptions
                Spacer(minLength: 0)
                hint(canvasVM.isDrawingMode
                     ? "Selecione e mova anotações, imagens e formas (ou use a caneta sobre a seleção)"
                     : "Navegue e selecione texto no documento")
            }
        }
        .modifier(ToolbarRow(height: 40, fill: PixelTheme.surface, hairline: 1 / displayScale))
    }

    private var penOptions: some View {
        HStack(spacing: 2) {
            penButton("Tinteiro", icon: "pencil.tip", tool: .fountainPen)
            penButton("Caligráfica", icon: "paintbrush.pointed", tool: .calligraphy)
            penButton("Lápis", icon: "pencil", tool: .pencil)
        }
        .padding(2)
        .modifier(OptionBorder())
        .fixedSize()
    }

    private func penButton(_ title: LocalizedStringKey, icon: String, tool: ToolType) -> some View {
        segmentButton(isSelected: canvasVM.activeTool == tool) {
            if canvasVM.activeTool != tool {
                canvasVM.selectTool(tool)
            }
        } label: {
            Image(systemName: icon)
                .frame(width: 16, height: 14)
        }
        .accessibilityLabel(Text(title))
        .help(Text(title))
    }

    private var selectionOptions: some View {
        HStack(spacing: 2) {
            segmentButton("Leitura", isSelected: !canvasVM.isDrawingMode) {
                canvasVM.enableReadingMode()
            }
            .accessibilityLabel("Modo de leitura")
            .help("Navegar e selecionar texto do PDF")

            segmentButton("Selecionar objetos", isSelected: canvasVM.isDrawingMode) {
                canvasVM.selectTool(.select)
            }
            .accessibilityLabel("Selecionar objetos")
            .help("Selecionar, redimensionar e mover anotações, imagens e formas")
        }
        .padding(2)
        .modifier(OptionBorder())
        .fixedSize()
    }

    private var colorOptions: some View {
        HStack(spacing: 6) {
            optionLabel("Cor")
            ForEach(settings.penPresets) { swatch in
                presetColorButton(swatch.color, name: swatch.name)
            }

            PenColorTriggerButton(
                color: canvasVM.strokeColor,
                toolContext: canvasVM.colorToolContext,
                isOpen: isColorPopoverPresented
            ) {
                let willOpen = !isColorPopoverPresented
                isSizePopoverPresented = false
                isTextSizePopoverPresented = false
                isShapePopoverPresented = false
                isNoteSettingsPresented = false
                if canvasVM.activeTool == .textBox {
                    canvasVM.isTextStylePopoverPresented = willOpen
                }
                isColorPopoverPresented = willOpen
            }
            .popover(isPresented: $isColorPopoverPresented, arrowEdge: .bottom) {
                PenColorPopoverView(
                    color: Binding(
                        get: { canvasVM.strokeColor },
                        set: { canvasVM.applyStrokeColor($0) }
                    ),
                    toolContext: canvasVM.colorToolContext,
                    onClose: { isColorPopoverPresented = false }
                )
                .presentationBackground(PixelTheme.paper)
            }
        }
        .fixedSize()
    }

    private func presetColorButton(_ color: Color, name: String) -> some View {
        let activeComponents = PenColorComponents.from(canvasVM.strokeColor)
        let displayOpacity = canvasVM.activeTool == .highlighter
            ? Double(CanvasViewModel.highlighterOpacity)
            : PenColorComponents.clampedOpacity(activeComponents.opacity, for: canvasVM.colorToolContext)
        let display = PenColorComponents.from(color).withOpacity(displayOpacity).swiftUIColor
        let isSelected = activeComponents.matchesPreset(color)
        let isHovered = hoveredPresetName == name
        let borderColor: Color = isSelected
            ? PixelTheme.accent
            : (isHovered ? PixelTheme.inkSecondary : PixelTheme.borderStrong)

        return Button {
            canvasVM.applyPresetColor(color)
        } label: {
            ZStack {
                Circle()
                    .fill(PixelTheme.paper)

                Circle()
                    .fill(display)
                    .frame(width: 16, height: 16)

                Circle()
                    .strokeBorder(borderColor, lineWidth: isSelected ? 1.5 : 1)

                if isSelected {
                    Image(systemName: "checkmark")
                        .font(PixelTheme.uiFont(size: 7.5, weight: .bold))
                        .foregroundStyle(PixelTheme.ink)
                        .frame(width: 12, height: 12)
                        .background(PixelTheme.paper.opacity(0.90), in: Circle())
                }
            }
            .frame(width: 22, height: 22)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            hoveredPresetName = hovering ? name : (hoveredPresetName == name ? nil : hoveredPresetName)
        }
        .accessibilityLabel(Text("Cor \(name)"))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .help("\(name) (\(PenColorComponents.from(color).hex6))")
    }

    private func sizeOptions(_ title: LocalizedStringKey) -> some View {
        HStack(spacing: 6) {
            optionLabel(title)
            Button {
                isColorPopoverPresented = false
                isTextSizePopoverPresented = false
                isShapePopoverPresented = false
                isNoteSettingsPresented = false
                isSizePopoverPresented.toggle()
            } label: {
                HStack(spacing: 5) {
                    Text("\(Int(canvasVM.strokeWidth)) pt")
                        .monospacedDigit()
                    Image(systemName: "chevron.down")
                        .font(PixelTheme.uiFont(size: 9, weight: .semibold))
                }
                .modifier(OptionPill())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(strokeSizeTitle)
            .accessibilityValue("\(Int(canvasVM.strokeWidth)) pt")
            .help(strokeSizeTitle)
            .popover(isPresented: $isSizePopoverPresented) {
                strokeSizePopoverContent
            }
        }
        .fixedSize()
    }

    private var textFontSizeOptions: some View {
        HStack(spacing: 6) {
            optionLabel("Fonte")
            Button {
                let willOpen = !isTextSizePopoverPresented
                isColorPopoverPresented = false
                isSizePopoverPresented = false
                isShapePopoverPresented = false
                isNoteSettingsPresented = false
                if canvasVM.activeTool == .textBox {
                    canvasVM.isTextStylePopoverPresented = willOpen
                }
                isTextSizePopoverPresented = willOpen
            } label: {
                HStack(spacing: 5) {
                    Text("\(Int(canvasVM.textFontSize.rounded())) pt")
                        .monospacedDigit()
                    Image(systemName: "chevron.down")
                        .font(PixelTheme.uiFont(size: 9, weight: .semibold))
                }
                .modifier(OptionPill())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Tamanho da fonte")
            .accessibilityValue("\(Int(canvasVM.textFontSize.rounded())) pt")
            .help("Tamanho da fonte")
            .popover(isPresented: $isTextSizePopoverPresented) {
                textFontSizePopoverContent
            }
        }
        .fixedSize()
    }

    private func syncTextStylePopoverState(colorOpen: Bool, textSizeOpen: Bool) {
        let shouldHoldEditor = canvasVM.activeTool == .textBox && (colorOpen || textSizeOpen)
        let wasHeld = canvasVM.isTextStylePopoverPresented
        canvasVM.isTextStylePopoverPresented = shouldHoldEditor
        if wasHeld && !shouldHoldEditor && canvasVM.activeTool == .textBox && canvasVM.editingTextBlockID != nil {
            DispatchQueue.main.async {
                canvasVM.restoreTextEditorFocus()
            }
        }
    }

    private var textFontSizePopoverContent: some View {
        let presets: [CGFloat] = [12, 15, 20, 28]
        return VStack(spacing: 14) {
            Text("Tamanho da fonte")
                .font(PixelTheme.uiFont(size: 13, weight: .semibold))
                .foregroundStyle(PixelTheme.ink)

            HStack(spacing: 6) {
                ForEach(presets, id: \.self) { size in
                    segmentButton(
                        LocalizedStringKey("\(Int(size))"),
                        isSelected: abs(canvasVM.textFontSize - size) < 0.5
                    ) {
                        canvasVM.textFontSize = size
                    }
                }
            }
            .padding(2)
            .modifier(OptionBorder())

            VStack(spacing: 4) {
                Slider(value: $canvasVM.textFontSize, in: TextBlockLayout.fontSizeRange, step: 1) {
                    Text("Tamanho da fonte")
                }
                .labelsHidden()
                .tint(PixelTheme.accent)

                Text("\(Int(canvasVM.textFontSize.rounded())) pt")
                    .font(PixelTheme.uiFont(size: 11))
                    .monospacedDigit()
                    .foregroundStyle(PixelTheme.muted)
            }
        }
        .padding(16)
        .frame(width: 210)
        .studioCard()
        .background(PixelTheme.paper)
    }

    private var separator: some View {
        Rectangle()
            .fill(PixelTheme.border)
            .frame(width: 1 / displayScale, height: 20)
            .accessibilityHidden(true)
    }

    private func primaryTool(
        _ title: LocalizedStringKey, icon: String, isSelected: Bool, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            primaryLabel(title, icon: icon, isSelected: isSelected)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func primaryLabel(_ title: LocalizedStringKey, icon: String, isSelected: Bool = false) -> some View {
        Label(title, systemImage: icon)
            .labelStyle(.titleAndIcon)
            .font(PixelTheme.uiFont(size: 12, weight: .medium))
            .foregroundStyle(isSelected ? PixelTheme.accent : PixelTheme.inkSecondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .studioActiveTool(isSelected)
            .contentShape(Rectangle())
            .fixedSize()
    }

    private func iconLabel(_ icon: String, color: Color = PixelTheme.inkSecondary) -> some View {
        Image(systemName: icon)
            .font(PixelTheme.uiFont(size: 13, weight: .medium))
            .foregroundStyle(color)
            .frame(width: 26, height: 26)
            .contentShape(Rectangle())
    }

    private func segmentButton(_ title: LocalizedStringKey, isSelected: Bool, action: @escaping () -> Void) -> some View {
        segmentButton(isSelected: isSelected, action: action) {
            Text(title)
        }
    }

    private func segmentButton<Label: View>(
        isSelected: Bool,
        action: @escaping () -> Void,
        @ViewBuilder label: () -> Label
    ) -> some View {
        Button(action: action) {
            label()
                .font(PixelTheme.uiFont(size: 11, weight: .medium))
                .foregroundStyle(isSelected ? PixelTheme.accent : PixelTheme.inkSecondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                    isSelected ? PixelTheme.accentSoft : PixelTheme.paper,
                    in: RoundedRectangle(cornerRadius: PixelTheme.pillRadius)
                )
                .contentShape(Rectangle())
                .fixedSize()
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func optionLabel(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .font(PixelTheme.uiFont(size: 11, weight: .medium))
            .foregroundStyle(PixelTheme.muted)
    }

    private func hint(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .font(PixelTheme.uiFont(size: 11.5))
            .foregroundStyle(PixelTheme.muted)
            .lineLimit(1)
            .truncationMode(.tail)
            .layoutPriority(-1)
    }

    private func exportPDF() {
        canvasVM.commitActiveTextEdits()
        canvasVM.clearSelection()
        guard let note = viewModel.selectedNote else { return }
        PDFExportService.shared.exportPDF(for: note, viewModel: viewModel)
    }

    // MARK: - Stroke / Eraser Size Popover

    /// Active min...max range for the width slider — wider for the eraser and highlighter.
    private var activeWidthRange: ClosedRange<CGFloat> {
        switch canvasVM.activeTool {
        case .eraser: return 4...40
        case .highlighter: return 8...36
        default: return 1...16
        }
    }

    /// Size presets computed proportionally (12% / 35% / 65% / 90%) across the
    /// active tool's range, so the eraser (4...40) and ink tools (1...16) each
    /// get sensible, distinct stops without hardcoding two parallel tables.
    private var sizePresets: [(label: String, value: CGFloat)] {
        let range = activeWidthRange
        let span = range.upperBound - range.lowerBound
        let fractions: [(String, CGFloat)] = [("P", 0.12), ("M", 0.35), ("G", 0.65), ("GG", 0.90)]
        return fractions.map { label, fraction in
            (label, (range.lowerBound + span * fraction).rounded())
        }
    }

    /// Maps the current stroke width into a fixed 8...56pt diameter so the
    /// preview scales visibly but never breaks the popover's layout, whether
    /// the active range is the narrow ink range or the wide eraser range.
    private func previewDiameter(for width: CGFloat) -> CGFloat {
        let range = activeWidthRange
        let clamped = min(max(width, range.lowerBound), range.upperBound)
        let fraction = (clamped - range.lowerBound) / (range.upperBound - range.lowerBound)
        return 8 + fraction * (56 - 8)
    }

    private var strokeSizePopoverContent: some View {
        VStack(spacing: 14) {
            Text(strokeSizeTitle)
                .font(PixelTheme.uiFont(size: 13, weight: .semibold))
                .foregroundStyle(PixelTheme.ink)

            let diameter = previewDiameter(for: canvasVM.strokeWidth)
            Circle()
                .fill(canvasVM.activeTool == .eraser ? PixelTheme.border : canvasVM.strokeColor)
                .overlay {
                    if canvasVM.activeTool == .eraser {
                        Circle().strokeBorder(PixelTheme.muted, lineWidth: 1.5)
                    }
                }
                .frame(width: diameter, height: diameter)
                .frame(width: 64, height: 64)
                .accessibilityHidden(true)

            HStack(spacing: 6) {
                ForEach(sizePresets, id: \.label) { preset in
                    segmentButton(
                        LocalizedStringKey(preset.label),
                        isSelected: abs(canvasVM.strokeWidth - preset.value) < 0.75
                    ) {
                        canvasVM.strokeWidth = preset.value
                    }
                }
            }
            .padding(2)
            .modifier(OptionBorder())

            VStack(spacing: 4) {
                Slider(value: $canvasVM.strokeWidth, in: activeWidthRange) {
                    Text(strokeSizeTitle)
                }
                .labelsHidden()
                .tint(PixelTheme.accent)

                Text("\(Int(canvasVM.strokeWidth)) pt")
                    .font(PixelTheme.uiFont(size: 11))
                    .monospacedDigit()
                    .foregroundStyle(PixelTheme.muted)
            }
        }
        .padding(16)
        .frame(width: 210)
        .studioCard()
        .background(PixelTheme.paper)
    }

    private struct ToolbarRow: ViewModifier {
        let height: CGFloat
        let fill: Color
        let hairline: CGFloat

        func body(content: Content) -> some View {
            content
                .padding(.horizontal, 16)
                .frame(height: height)
                .background(fill)
                .overlay(alignment: .bottom) {
                    Rectangle().fill(PixelTheme.border).frame(height: hairline)
                }
        }
    }

    private struct OptionBorder: ViewModifier {
        func body(content: Content) -> some View {
            let outline = RoundedRectangle(cornerRadius: PixelTheme.controlRadius)
            content
                .background(PixelTheme.paper, in: outline)
                .overlay {
                    outline.strokeBorder(PixelTheme.border)
                        .allowsHitTesting(false)
                }
        }
    }

    private struct OptionPill: ViewModifier {
        func body(content: Content) -> some View {
            content
                .font(PixelTheme.uiFont(size: 11, weight: .medium))
                .foregroundStyle(PixelTheme.inkSecondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .modifier(OptionBorder())
        }
    }
}
