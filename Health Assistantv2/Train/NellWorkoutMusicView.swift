import MusicKit
import SwiftUI

/// Optional control of the existing system Music player. The workout's clock,
/// set logging and persistence never depend on media playback.
struct NellWorkoutMusicView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var authorization = MusicAuthorization.currentStatus
    @State private var requesting = false

    var body: some View {
        NellScreen {
            NellSectionHeader(title: "Workout music", subtitle: "Control your existing Music app queue while you train.")
            if authorization == .authorized {
                NellAppleMusicControls()
            } else {
                NellCard {
                    VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                        Label("Apple Music", systemImage: "music.note")
                            .font(Theme.FontToken.cardTitle)
                            .foregroundStyle(NellPalette.textPrimary)
                        Text("Connect only if you want Nell to control Music playback. You can also use your usual music app independently.")
                            .font(Theme.FontToken.secondaryBody)
                            .foregroundStyle(NellPalette.textSecondary)
                        if authorization == .denied || authorization == .restricted {
                            Text("Music access is unavailable. Change your permission in iPhone Settings if you want to enable it.")
                                .font(Theme.FontToken.caption)
                                .foregroundStyle(NellPalette.textSecondary)
                        } else {
                            Button(requesting ? "Requesting access…" : "Connect Apple Music") {
                                requesting = true
                                Task { @MainActor in
                                    defer { requesting = false }
                                    authorization = await MusicAuthorization.request()
                                }
                            }
                            .buttonStyle(.nellPrimary)
                            .disabled(requesting)
                        }
                    }
                }
            }
            Text("Nell does not upload music history, change your queue automatically or play music without an explicit action.")
                .font(Theme.FontToken.caption)
                .foregroundStyle(NellPalette.textSecondary)
        }
        .navigationTitle("Music")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        .onAppear { authorization = MusicAuthorization.currentStatus }
    }
}

/// Created only once MusicKit access has been granted.
private struct NellAppleMusicControls: View {
    @ObservedObject private var state = SystemMusicPlayer.shared.state
    @State private var working = false
    @State private var error: String?

    private var player: SystemMusicPlayer { .shared }
    private var isPlaying: Bool { state.playbackStatus == .playing }

    var body: some View {
        NellCard {
            VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                Label(isPlaying ? "Playing" : "Not playing", systemImage: "music.note")
                    .font(Theme.FontToken.cardTitle)
                    .foregroundStyle(NellPalette.textPrimary)

                HStack(spacing: Theme.Spacing.sm) {
                    Button {
                        perform { try await player.skipToPreviousEntry() }
                    } label: {
                        Image(systemName: "backward.end.fill")
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.nellSecondary)
                    .accessibilityLabel("Previous track")

                    Button {
                        perform {
                            if isPlaying { player.pause() }
                            else { try await player.play() }
                        }
                    } label: {
                        Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.nellPrimary)
                    .accessibilityLabel(isPlaying ? "Pause music" : "Play music")

                    Button {
                        perform { try await player.skipToNextEntry() }
                    } label: {
                        Image(systemName: "forward.end.fill")
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.nellSecondary)
                    .accessibilityLabel("Next track")
                }
                .disabled(working)

                if let error {
                    Label(error, systemImage: "exclamationmark.circle")
                        .font(Theme.FontToken.caption)
                        .foregroundStyle(NellPalette.textSecondary)
                }
                Text("Choose an album or playlist in Music first if there is no current queue.")
                    .font(Theme.FontToken.caption)
                    .foregroundStyle(NellPalette.textSecondary)
            }
        }
    }

    private func perform(_ action: @escaping @MainActor () async throws -> Void) {
        guard !working else { return }
        working = true
        error = nil
        Task { @MainActor in
            defer { working = false }
            do { try await action() }
            catch { self.error = "Music playback could not be changed. Open Music and check your current queue or connection." }
        }
    }
}
