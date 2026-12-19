import AppKit
import SwiftUI

enum TabletShortcutFormatter {
  static func format(modifiers: NSEvent.ModifierFlags, characters: String?, keyCode: UInt16) -> String {
    let flags = modifiers.intersection([.control, .option, .shift, .command])
    var result = ""
    if flags.contains(.control) { result += "⌃" }
    if flags.contains(.option) { result += "⌥" }
    if flags.contains(.shift) { result += "⇧" }
    if flags.contains(.command) { result += "⌘" }
    let key = characters?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    return result + ((key?.isEmpty == false) ? key! : "Tecla \(keyCode)")
  }
}

struct TabletSettingsView: View {
  @EnvironmentObject var settings: AppSettingsStore
  @EnvironmentObject var tabletDriver: TabletDriverManager
  @State private var confirmReset = false
  @State private var recordingSource: TabletButtonSource?
  @State private var recorder: Any?
  @State private var recordingHint = false
  @State private var actionKind: [TabletButtonSource: String] = [:]
  private var prefs: TabletDriverSettings { settings.tabletDriverSettings }

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 20) {
        VStack(alignment: .leading, spacing: 5) {
          Text("Mesa Digitalizadora").font(.largeTitle.bold()).foregroundStyle(PixelTheme.ink)
          Text("Configure a área da tela e os botões da caneta.").foregroundStyle(PixelTheme.inkSecondary)
        }
        card("Driver e dispositivo") { driverCard }
        card("Permissões do macOS") { permissionsCard }
        card("Região da tela") { screenCard }
        card("Atalhos dos botões") { bindingsCard }
      }.padding(28).frame(maxWidth: 760, alignment: .leading)
    }.background(PixelTheme.paper)
      .onDisappear { stopRecording() }
      .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in tabletDriver.recheck() }
      .alert("Restaurar padrões?", isPresented: $confirmReset) {
        Button("Cancelar", role: .cancel) {}
        Button("Restaurar", role: .destructive) {
          actionKind.removeAll()
          stopRecording()
          var p = settings.tabletDriverSettings; let enabled = p.useEasyNotesDriver
          let defaults = TabletDriverSettings(); p.screenTarget = defaults.screenTarget
          p.preserveAspectRatio = defaults.preserveAspectRatio; p.buttonBindings = defaults.buttonBindings
          p.useEasyNotesDriver = enabled; settings.tabletDriverSettings = p
        }
      } message: { Text("Os destinos e atalhos dos botões voltarão aos valores padrão.") }
  }
  private func card<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
    VStack(alignment: .leading, spacing: 14) { Text(title).font(.headline).foregroundStyle(PixelTheme.ink); content() }
      .padding(18).frame(maxWidth: .infinity, alignment: .leading).background(PixelTheme.surface)
      .overlay(RoundedRectangle(cornerRadius: 14).stroke(PixelTheme.border)).clipShape(RoundedRectangle(cornerRadius: 14))
  }
  @ViewBuilder private var driverCard: some View {
    Text(tabletDriver.connectedDeviceName ?? "Nenhuma mesa conectada").foregroundStyle(PixelTheme.inkSecondary)
    switch tabletDriver.status {
    case .noneInstalled: status("Nenhum driver detectado", "Conecte a mesa e ative o driver para configurar a caneta."); Button("Ativar driver do Easy Notes") { tabletDriver.activateEasyNotesDriver() }
    case .wacomInstalledInactive: status("Driver Wacom instalado, mas inativo", "A mesa pode usar o driver integrado enquanto o app estiver aberto."); Button("Usar driver do Easy Notes") { tabletDriver.activateEasyNotesDriver() }
    case .wacomActive: status("Driver Wacom ativo", "O driver Wacom controla a mesa. Para trocar, pause o agente Wacom e confirme a ativação no Easy Notes."); Button("Substituir pelo driver do Easy Notes") { tabletDriver.replaceWacomDriver() }
    case .needsPermissions: status("Faltam permissões do macOS", "Autorize o Easy Notes em Privacidade e Segurança.")
    case .easyNotesActive: status("Driver do Easy Notes ativo", "Funciona enquanto o Easy Notes estiver aberto."); Button("Voltar para o driver Wacom") { tabletDriver.revertToWacomDriver() }
    case .conflictExclusiveAccess: status("A mesa ainda está em uso pelo Wacom", "Nos Ajustes do Sistema, procure os itens de início de sessão e desative a atividade em segundo plano da Wacom, se disponível."); Button("Abrir Ajustes do Sistema") { tabletDriver.openSystemSettings(.loginItems) }; Button("Tentar novamente") { tabletDriver.activateEasyNotesDriver() }; Button("Voltar para o driver Wacom") { tabletDriver.revertToWacomDriver() }
    }
    if tabletDriver.exclusiveAccessWarning && tabletDriver.status != .conflictExclusiveAccess { Text("A mesa ainda está em uso pelo Wacom.").foregroundStyle(PixelTheme.danger) }
  }
  private func status(_ title: String, _ detail: String) -> some View { VStack(alignment: .leading, spacing: 4) { Text(title).font(.subheadline.bold()).foregroundStyle(PixelTheme.ink); Text(detail).foregroundStyle(PixelTheme.inkSecondary) } }
  private var permissionsCard: some View {
    VStack(alignment: .leading) {
      permissionRow("Monitoramento de Entrada", granted: tabletDriver.inputMonitoringGranted) { tabletDriver.openSystemSettings(.inputMonitoring) }
      Divider().overlay(PixelTheme.border)
      permissionRow("Acessibilidade", granted: tabletDriver.accessibilityGranted) { tabletDriver.openSystemSettings(.accessibility) }
      Button("Reverificar") { tabletDriver.recheck() }
    }
  }
  private func permissionRow(_ title: String, granted: Bool, action: @escaping () -> Void) -> some View {
    HStack { Text(title).foregroundStyle(PixelTheme.ink); Spacer(); Text(granted ? "✓ Permitido" : "Pendente").foregroundStyle(granted ? PixelTheme.success : PixelTheme.inkSecondary); Button("Abrir \(title)", action: action).accessibilityLabel("Abrir ajustes de \(title)") }.padding(.vertical, 5)
  }
  private var screenCard: some View {
    VStack(alignment: .leading, spacing: 12) {
      Picker("Destino", selection: Binding(get: { targetKind }, set: setTargetKind)) { Text("Tela principal").tag(0); Text("Monitor específico").tag(1); Text("Todas as telas").tag(2) }
      if targetKind == 1 {
        Picker("Monitor", selection: Binding(get: { selectedDisplay }, set: { setTarget(.specificDisplay(displayID: $0)) })) { ForEach(tabletDriver.availableDisplays, id: \.displayID) { d in Text(d.name.isEmpty ? "Monitor \(d.displayID)" : d.name).tag(d.displayID) } }
        if tabletDriver.missingDisplayWarning { Label("Monitor escolhido desconectado — usando a tela principal.", systemImage: "exclamationmark.triangle.fill").foregroundStyle(PixelTheme.danger) }
      }
      Toggle(isOn: Binding(get: { prefs.preserveAspectRatio }, set: { value in update { $0.preserveAspectRatio = value } })) { VStack(alignment: .leading) { Text("Manter proporção").foregroundStyle(PixelTheme.ink); Text("Usa uma área proporcional à tela para que um círculo desenhado continue redondo.").font(.caption).foregroundStyle(PixelTheme.inkSecondary) } }
    }
  }
  private var targetKind: Int { switch prefs.screenTarget { case .mainDisplay: 0; case .specificDisplay: 1; case .allDisplays: 2 } }
  private var selectedDisplay: UInt32 { if case .specificDisplay(let id) = prefs.screenTarget { return id }; return tabletDriver.availableDisplays.first?.displayID ?? 0 }
  private func setTargetKind(_ kind: Int) { if kind == 1 { setTarget(.specificDisplay(displayID: selectedDisplay)) } else { setTarget(kind == 2 ? .allDisplays : .mainDisplay) } }
  private func setTarget(_ target: ScreenMappingTarget) { update { $0.screenTarget = target } }
  private func update(_ change: (inout TabletDriverSettings) -> Void) { var p = settings.tabletDriverSettings; change(&p); settings.tabletDriverSettings = p; tabletDriver.recheck() }
  private var bindingsCard: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack { Spacer(); Button("Restaurar padrões") { confirmReset = true } }
      bindingRow("Botão 1 da caneta", source: .penButton1)
      bindingRow("Botão 2 da caneta", source: .penButton2)
      if (tabletDriver.connectedProfile?.expressKeyCount ?? 0) > 0 {
        Text("Teclas da mesa (ExpressKeys)").font(.subheadline.bold()).foregroundStyle(PixelTheme.ink)
        ForEach(0..<(tabletDriver.connectedProfile?.expressKeyCount ?? 0), id: \.self) { i in bindingRow("ExpressKey \(i + 1)", source: .expressKey(index: i)) }
      }
    }
  }
  private func bindingRow(_ title: String, source: TabletButtonSource) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      Text(title).foregroundStyle(PixelTheme.ink)
      Picker("Ação para \(title)", selection: Binding(get: { actionKind[source] ?? kind(prefs.buttonBindings[source] ?? .none) }, set: { choose($0, source: source) })) {
        Text("Nenhuma ação").tag("none"); Text("Clique do mouse").tag("mouse"); Text("Atalho personalizado").tag("shortcut"); Text("Ação do Easy Notes").tag("easy")
      }.accessibilityLabel("Ação para \(title)")
      let kindValue = actionKind[source] ?? kind(prefs.buttonBindings[source] ?? .none)
      if kindValue == "mouse" { Picker("Clique", selection: Binding(get: { mouseValue(source) }, set: { setAction(.mouseClick($0), source: source) })) { Text("Esquerdo").tag(TabletMouseButton.left); Text("Direito").tag(TabletMouseButton.right); Text("Meio").tag(TabletMouseButton.middle); Text("Duplo").tag(TabletMouseButton.doubleClick) } }
      if kindValue == "shortcut" { HStack { Text(prefs.buttonBindings[source].map(shortcutLabel) ?? "Nenhum atalho").foregroundStyle(PixelTheme.inkSecondary); Button(recordingSource == source ? "Aguardando atalho (Esc para cancelar)..." : "Gravar atalho") { if recordingSource == source { stopRecording() } else { beginRecording(source) } }; if recordingHint && recordingSource == source { Text("Escolha outra combinação").foregroundStyle(PixelTheme.danger) } } }
      if kindValue == "easy" { Picker("Ação", selection: Binding(get: { easyValue(source) }, set: { setEasy($0, source: source) })) { Text("Alternar borracha").tag("eraser"); Text("Abrir menu radial").tag("radial"); Text("Desfazer").tag("undo"); Text("Refazer").tag("redo"); Text("Alternar modo leitura").tag("reading"); Text("Selecionar ferramenta").tag("tool") }; if easyValue(source) == "tool" { Picker("Ferramenta", selection: Binding(get: { selectedTool(source) }, set: { setAction(.easyNotesAction(.selectTool($0)), source: source) })) { ForEach(ToolType.allCases, id: \.self) { Text($0.rawValue).tag($0) } } } }
    }.padding(.vertical, 6)
  }
  private func kind(_ action: TabletButtonAction) -> String { switch action { case .none: "none"; case .mouseClick: "mouse"; case .keyboardShortcut: "shortcut"; case .easyNotesAction: "easy" } }
  private func choose(_ k: String, source: TabletButtonSource) { actionKind[source] = k; if k == "none" { setAction(.none, source: source) }; if k == "mouse" { setAction(.mouseClick(.left), source: source) }; if k == "easy" { setAction(.easyNotesAction(.toggleEraser), source: source) };  }
  private func setAction(_ action: TabletButtonAction, source: TabletButtonSource) { update { $0.buttonBindings[source] = action } }
  private func mouseValue(_ source: TabletButtonSource) -> TabletMouseButton { if case .mouseClick(let v) = prefs.buttonBindings[source] { return v }; return .left }
  private func easyValue(_ source: TabletButtonSource) -> String { guard case .easyNotesAction(let a) = prefs.buttonBindings[source] else { return "eraser" }; return switch a { case .toggleEraser: "eraser"; case .openRadialMenu: "radial"; case .undo: "undo"; case .redo: "redo"; case .toggleReadingMode: "reading"; case .selectTool: "tool" } }
  private func setEasy(_ value: String, source: TabletButtonSource) { let action: TabletEasyNotesAction = switch value { case "radial": .openRadialMenu; case "undo": .undo; case "redo": .redo; case "reading": .toggleReadingMode; case "tool": .selectTool(.fountainPen); default: .toggleEraser }; setAction(.easyNotesAction(action), source: source) }
  private func selectedTool(_ source: TabletButtonSource) -> ToolType { if case .easyNotesAction(.selectTool(let t)) = prefs.buttonBindings[source] { return t }; return .fountainPen }
  private func shortcutLabel(_ action: TabletButtonAction) -> String { if case .keyboardShortcut(_, _, let label) = action { return label }; return "Nenhum atalho" }
  private func stopRecording() {
    if let recorder { NSEvent.removeMonitor(recorder) }
    recorder = nil
    recordingSource = nil
    recordingHint = false
  }
  private func beginRecording(_ source: TabletButtonSource) {
    stopRecording()
    recordingSource = source
    recordingHint = false
    recorder = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
      if event.keyCode == 53 {
        DispatchQueue.main.async { stopRecording() }
        return nil
      }
      let allowed = event.modifierFlags.intersection([.command, .option, .control, .shift])
      let modifierOnly: Set<UInt16> = [55, 54, 56, 60, 58, 61]
      guard !allowed.isEmpty, !modifierOnly.contains(event.keyCode) else {
        DispatchQueue.main.async { recordingHint = true }
        return nil
      }
      let label = TabletShortcutFormatter.format(
        modifiers: event.modifierFlags, characters: event.characters, keyCode: event.keyCode)
      DispatchQueue.main.async {
        setAction(.keyboardShortcut(
          keyCode: event.keyCode,
          modifiersRawValue: UInt64(allowed.rawValue),
          displayLabel: label), source: source)
        stopRecording()
      }
      return nil
    }
  }
}
