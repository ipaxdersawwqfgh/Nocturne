import SwiftUI

struct HUDView: View {
    @ObservedObject var state: HUDState

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.clear.ignoresSafeArea() // Take up the full window space
            
            if state.isPresented {
                capsuleContent
                    .transition(
                        .asymmetric(
                            insertion: .scale(scale: 0.1).combined(with: .opacity).combined(with: .offset(y: 80)),
                            removal: .scale(scale: 0.1).combined(with: .opacity).combined(with: .offset(y: 80))
                        )
                    )
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.spring(response: 0.45, dampingFraction: 0.7), value: state.isPresented)
        .animation(.spring(response: 0.4, dampingFraction: 0.75), value: state.isShowingBars)
        .animation(.spring(response: 0.4, dampingFraction: 0.75), value: state.text)
        .animation(.spring(response: 0.4, dampingFraction: 0.75), value: state.isLocked)
    }
    
    @State private var glowLevel: CGFloat = 0
    let glowTimer = Timer.publish(every: 1.0/15, on: .main, in: .common).autoconnect()
    
    private var capsuleContent: some View {
        HStack(spacing: 12) {
            if state.isShowingBars {
                SwiftUIWaveBars(levelProvider: state.levelProvider, isIndeterminate: state.isIndeterminate)
                    .frame(width: 30, height: 20)
                
                if state.isLocked {
                    HStack(spacing: 8) {
                        Button {
                            state.onCancel?()
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 20))
                                .foregroundStyle(.white.opacity(0.8), .white.opacity(0.2))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        
                        Button {
                            state.onFinish?()
                        } label: {
                            Image(systemName: "stop.circle.fill")
                                .font(.system(size: 20))
                                .foregroundStyle(Color(red: 0.8, green: 0.8, blue: 1.0), .white.opacity(0.2))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    .transition(.opacity.combined(with: .move(edge: .trailing)).combined(with: .scale(scale: 0.5)))
                }
            } else if !state.text.isEmpty {
                Text(state.text)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(
            Capsule()
                .fill(Color.black.opacity(0.55))
                .background(.ultraThinMaterial, in: Capsule())
                .shadow(color: .black.opacity(0.2), radius: 10, x: 0, y: 5)
                .shadow(color: Color(red: 0.8, green: 0.8, blue: 1.0).opacity(Double(glowLevel * 0.6)), radius: 8 + (glowLevel * 12), x: 0, y: 0)
        )
        // Elevate it nicely from the bottom of the window
        .padding(.bottom, 56)
        .onReceive(glowTimer) { _ in
            if state.isShowingBars && !state.isIndeterminate {
                let lvl = CGFloat(state.levelProvider?() ?? 0)
                withAnimation(.linear(duration: 1.0/15)) {
                    glowLevel = min(1.0, max(0, lvl))
                }
            } else if state.isIndeterminate {
                // Iridiscente/giratorio simulado por un pulso continuo
                withAnimation(.easeInOut(duration: 0.5)) {
                    glowLevel = glowLevel > 0.5 ? 0.2 : 0.8
                }
            } else {
                withAnimation(.linear(duration: 0.2)) {
                    glowLevel = 0
                }
            }
        }
    }
}

class HUDState: ObservableObject {
    @Published var isPresented = false
    @Published var isShowingBars = false
    @Published var isIndeterminate = false
    @Published var isLocked = false
    @Published var text = ""
    var levelProvider: (() -> Float)? = nil
    var onFinish: (() -> Void)? = nil
    var onCancel: (() -> Void)? = nil
}

struct SwiftUIWaveBars: View {
    let levelProvider: (() -> Float)?
    let isIndeterminate: Bool
    
    @State private var phase: CGFloat = 0
    @State private var heights: [CGFloat] = [0.16, 0.16, 0.16, 0.16]
    let gains: [CGFloat] = [0.85, 1.15, 1.0, 0.9]
    
    let timer = Timer.publish(every: 1.0/20, on: .main, in: .common).autoconnect()

    var body: some View {
        HStack(spacing: 4.5) {
            ForEach(0..<4) { i in
                Capsule()
                    .fill(LinearGradient(colors: [Color(red: 0.8, green: 0.8, blue: 1.0), .white], startPoint: .bottom, endPoint: .top))
                    .frame(width: 3.5, height: max(3.5, heights[i] * 20))
            }
        }
        .onReceive(timer) { _ in
            step()
        }
    }
    
    private func step() {
        phase += 0.66 // Tripled step to match 20fps instead of 60fps
        let level = CGFloat(levelProvider?() ?? 0)
        let lvl = max(0, min(1, level))
        for i in 0..<4 {
            let o1 = 0.5 + 0.5 * sin(phase + CGFloat(i) * 1.05)
            let o2 = 0.5 + 0.5 * sin(phase * 1.7 + CGFloat(i) * 2.1)
            let osc = 0.65 * o1 + 0.35 * o2
            let target: CGFloat
            if !isIndeterminate {
                target = 0.10 + 0.06 * osc + lvl * gains[i] * (0.30 + 0.70 * osc)
            } else {
                target = 0.20 + 0.55 * osc
            }
            let clamped = min(1, target)
            let rate: CGFloat = clamped > heights[i] ? 0.55 : 0.30
            heights[i] += (clamped - heights[i]) * rate
        }
    }
}
