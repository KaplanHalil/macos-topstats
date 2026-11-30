import AppKit
import SwiftUI

/// `TopStats --snapshot <dir>` samples for a few seconds, then renders the
/// menu bar strip and every panel tab to PNG files and quits. Used to make
/// the README images and to check layouts without screen-recording access.
@MainActor
enum Snapshot {
    static func run(into directory: URL, sampler: Sampler, state: PanelState, seconds: TimeInterval) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        sampler.panelVisible = true
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) {
            for appearance in [NSAppearance.Name.darkAqua, .aqua] {
                let suffix = appearance == .darkAqua ? "dark" : "light"
                let menuBar = appearance == .darkAqua ? NSColor(white: 0.17, alpha: 1) : NSColor(white: 0.93, alpha: 1)
                render(BarView(sampler: sampler, state: state).padding(.horizontal, 6), appearance: appearance, background: menuBar,
                       to: directory.appendingPathComponent("bar-\(suffix).png"))
                for tab in Tab.allCases {
                    state.tab = tab
                    state.isOpen = true
                    render(PanelView(sampler: sampler, state: state, actions: .init(openActivityMonitor: {}, quit: {})),
                           appearance: appearance, background: .windowBackgroundColor,
                           to: directory.appendingPathComponent("panel-\(tab.rawValue)-\(suffix).png"))
                }
                state.showingSettings = true
                render(PanelView(sampler: sampler, state: state, actions: .init(openActivityMonitor: {}, quit: {})),
                       appearance: appearance, background: .windowBackgroundColor,
                       to: directory.appendingPathComponent("panel-settings-\(suffix).png"))
                state.showingSettings = false
            }
            state.tab = .cpu
            state.isOpen = true
            render(Hero(sampler: sampler, state: state), appearance: .darkAqua, background: .black,
                   to: directory.appendingPathComponent("hero.png"))
            NSApp.terminate(nil)
        }
    }

    private static func render<V: View>(_ view: V, appearance: NSAppearance.Name, background: NSColor, to url: URL) {
        let hosting = NSHostingView(rootView: view)
        hosting.appearance = NSAppearance(named: appearance)
        let size = hosting.fittingSize
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: appearance)
        window.backgroundColor = background
        hosting.frame = NSRect(origin: .zero, size: size)
        hosting.wantsLayer = true
        NSAppearance(named: appearance)?.performAsCurrentDrawingAppearance {
            hosting.layer?.backgroundColor = background.cgColor
        }
        window.contentView = hosting
        hosting.layoutSubtreeIfNeeded()
        hosting.displayIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.15))

        guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { return }
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }
}

/// README hero: a slice of a dark menu bar with the panel hanging below it.
private struct Hero: View {
    let sampler: Sampler
    let state: PanelState

    var body: some View {
        ZStack(alignment: .topTrailing) {
            LinearGradient(colors: [Color(red: 0.10, green: 0.12, blue: 0.28), Color(red: 0.32, green: 0.14, blue: 0.36), Color(red: 0.08, green: 0.06, blue: 0.14)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            VStack(alignment: .trailing, spacing: 6) {
                HStack(spacing: 14) {
                    BarView(sampler: sampler, state: state)
                    Image(systemName: "wifi").font(.system(size: 13, weight: .semibold))
                    Image(systemName: "switch.2").font(.system(size: 13, weight: .semibold))
                    Text("Mon 30 Nov  21:42").font(.system(size: 13, weight: .medium))
                }
                .padding(.horizontal, 14)
                .frame(width: 900, height: 28, alignment: .trailing)
                .background(Color.black.opacity(0.45))

                PanelView(sampler: sampler, state: state, actions: .init(openActivityMonitor: {}, quit: {}))
                    .background(Color(white: 0.16), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.white.opacity(0.12)))
                    .shadow(color: .black.opacity(0.5), radius: 24, y: 12)
                    .padding(.trailing, 250)
                    .padding(.bottom, 40)
            }
        }
        .frame(width: 900)
        .fixedSize(horizontal: false, vertical: true)
    }
}
