import FrontAMCore
import FrontAMPages
import SwiftUI
import UIKit

struct FavoritesCoverSettingsPage: View {
    private let library = AppContainer.shared.playlistLibrary
    @State private var selection = PlaylistCoverSelection()

    private var artwork: Artwork { library.playlist("favorites")?.artwork ?? FavoritesCoverArtwork.artwork }
    private var hasCustomCover: Bool {
        if case .image = artwork { return true }
        return false
    }

    var body: some View {
        Form {
            Section {
                ZStack(alignment: .bottomTrailing) {
                    ArtworkView(artwork: artwork, cornerRadius: 18, showsBorder: false, fillsSlot: true)
                        .frame(width: 200, height: 200)
                        .clipShape(.rect(cornerRadius: 18))
                        .overlay {
                            RoundedRectangle(cornerRadius: 18)
                                .strokeBorder(.black.opacity(0.05))
                        }
                    PlaylistCoverMenu(
                        selection: selection,
                        accessibilityLabel: "设置喜爱歌曲封面",
                        resetTitle: hasCustomCover ? "恢复默认封面" : nil,
                        onReset: resetCover
                    )
                    .padding(10)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            } footer: {
                Text("从相册、文件或相机选择图片作为「喜爱歌曲」的封面；恢复默认后显示内置封面。")
            }

            Section {
                Button("从相册选择", systemImage: "photo.on.rectangle") {
                    selection.start(.photoLibrary)
                }
                Button("拍照", systemImage: "camera") {
                    selection.start(.camera)
                }
                .disabled(!UIImagePickerController.isSourceTypeAvailable(.camera))
                Button("从文件选择", systemImage: "folder") {
                    selection.start(.files)
                }
                if hasCustomCover {
                    Button("恢复默认封面", systemImage: "arrow.uturn.backward", role: .destructive) {
                        resetCover()
                    }
                }
            }
        }
        .modifier(PlaylistCoverPicker(selection: selection))
        .onAppear {
            selection.onConfirmCrop = { cropped in
                library.setPlaylistArtwork("favorites", artwork: .image(Image(uiImage: cropped)))
            }
        }
        .navigationTitle("喜爱歌曲封面")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("account.favorites-cover")
    }

    private func resetCover() {
        library.resetPlaylistArtwork("favorites")
    }
}
