import RuckusCore
import SwiftUI
import UIKit

/// Everything after joining: connection status, ping, and the host-driven layout.
struct GameView: View {
    let session: ControllerSession
    let onLeave: () -> Void

    var body: some View {
        VStack(spacing: 24) {
            statusBar
            Spacer()
            content
            Spacer()
        }
        .padding()
        .navigationTitle(session.roomName ?? "Ruckus Room")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Leave", role: .destructive, action: onLeave)
            }
            ToolbarItem(placement: .primaryAction) {
                if session.isLeader, !otherPlayers.isEmpty {
                    Menu {
                        Section("Make someone else the leader") {
                            ForEach(otherPlayers) { player in
                                Button(player.name) { session.makeLeader(player.id) }
                            }
                        }
                    } label: {
                        Label("Leader", systemImage: "crown")
                    }
                }
            }
        }
        // Keep the screen awake while in a game.
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }

    private var otherPlayers: [Player] {
        (session.lobby?.players ?? []).filter { $0.id != session.playerID && $0.isConnected }
    }

    private var statusBar: some View {
        HStack {
            Circle()
                .fill(session.color.color)
                .frame(width: 14, height: 14)
            Text(session.name).font(.headline)
            if session.isLeader {
                Label("Leader", systemImage: "crown.fill")
                    .font(.caption)
                    .foregroundStyle(.yellow)
            }
            Spacer()
            if let me = session.lobby?.players.first(where: { $0.id == session.playerID }), me.score != 0 {
                Text("\(me.score) pts")
                    .font(.headline)
                    .monospacedDigit()
            }
            if let rtt = session.latestRTT {
                Text("\(Int((rtt * 1000).rounded())) ms")
                    .monospacedDigit()
                    .foregroundStyle(rtt > HostSession.slowRTT ? Color.red : Color.secondary)
            }
        }
    }

    @ViewBuilder private var content: some View {
        switch session.status {
        case .idle, .connecting:
            ProgressView("Connecting…")
        case .reconnecting(let attempt):
            ProgressView("Reconnecting (try \(attempt))…")
        case .joined:
            if let layout = session.layout {
                ControllerLayoutView(layout: layout) { session.sendInput($0) }
            } else {
                ProgressView()
            }
        case .disconnected(let reason):
            ContentUnavailableView {
                Label("Disconnected", systemImage: "wifi.slash")
            } description: {
                Text(reason ?? "Lost the connection to the TV.")
            } actions: {
                Button("Try again") { session.retry() }
            }
        case .kicked(let message):
            ContentUnavailableView("Removed from game", systemImage: "person.fill.xmark", description: Text(message))
        case .updateRequired:
            ContentUnavailableView("Update required", systemImage: "arrow.down.app", description: Text("Update Ruckus Room to join this TV."))
        }
    }
}
