//
//  SelectionBottomBar.swift
//  Palettes
//
//  Bottom action bar shown while a library is in select mode. Rendered as
//  ToolbarContent so it drops into a view's `.toolbar { ... }` and appears once
//  the tab bar is hidden. Labels carry a title as well as a symbol so the
//  items can move into a vertical bar or the overflow menu (iPhone Duo).
//

import SwiftUI

struct SelectionBottomBar: ToolbarContent {
    let count: Int
    /// Filled star = the first-selected item is already a favorite, so tapping
    /// will unfavorite; outline = tapping will favorite.
    var favoriteFilled: Bool = false
    let onDelete: () -> Void
    /// Shares the selection as plain text (the menu leaves it out when
    /// `onExport` is set).
    let onShare: () -> Void
    let onFavorite: () -> Void
    /// The other ways out of the Share menu. With any of these, Share opens
    /// a menu (text, link, PNGs, Photos) instead of sharing text at once.
    var onShareLink: (() -> Void)? = nil
    var onSharePNGs: (() -> Void)? = nil
    var onSavePNGsToPhotos: (() -> Void)? = nil
    /// Palettes only: the Export sheet for the selection (every format,
    /// with or without tags).
    var onExport: (() -> Void)? = nil
    /// Colors only: a palette from the selection, enabled for 2 to 20 items.
    var onCreatePalette: (() -> Void)? = nil

    private var canCreatePalette: Bool {
        (PaletteDraft.minimumColors...PaletteDraft.maximumColors).contains(count)
    }

    var body: some ToolbarContent {
        ToolbarItemGroup(placement: .bottomBar) {
            Button(role: .destructive, action: onDelete) {
                Label("Delete", systemImage: "trash")
            }
            .tint(.red)
            .disabled(count == 0)
            .accessibilityLabel(count == 1 ? "Delete 1 item" : "Delete \(count) items")

            Spacer()

            shareControl
                .disabled(count == 0)
                .accessibilityLabel(count == 1 ? "Share 1 item" : "Share \(count) items")

            Spacer()

            if let onCreatePalette {
                Button(action: onCreatePalette) {
                    Label("Create Palette", systemImage: "swatchpalette")
                }
                .disabled(!canCreatePalette)
                .accessibilityLabel("Create Palette from \(count) colors")
                .accessibilityHint(count < PaletteDraft.minimumColors ? "Select at least \(PaletteDraft.minimumColors) colors" : "")

                Spacer()
            }

            Button(action: onFavorite) {
                Label(favoriteFilled ? "Remove from Favorites" : "Add to Favorites",
                      systemImage: favoriteFilled ? "star.fill" : "star")
            }
            .disabled(count == 0)
            .accessibilityLabel(favoriteFilled ? "Remove from Favorites" : "Add to Favorites")
        }
    }

    @ViewBuilder
    private var shareControl: some View {
        if onShareLink != nil || onSharePNGs != nil || onSavePNGsToPhotos != nil || onExport != nil {
            Menu {
                if let onShareLink {
                    Button(action: onShareLink) {
                        Label("Share Link", systemImage: "link")
                    }
                }
                // Export… (palettes) stands in for Share as Text and Share
                // Images: its HEX List and PNG formats cover both, with a
                // choice of tags.
                if onExport == nil {
                    Button(action: onShare) {
                        Label("Share as Text", systemImage: "text.alignleft")
                    }
                }
                Section {
                    if let onExport {
                        Button(action: onExport) {
                            Label("Export…", systemImage: "square.and.arrow.up.on.square")
                        }
                    } else if let onSharePNGs {
                        Button(action: onSharePNGs) {
                            Label(count == 1 ? "Share Image" : "Share \(count) Images", systemImage: "photo.on.rectangle")
                        }
                    }
                    if let onSavePNGsToPhotos {
                        Button(action: onSavePNGsToPhotos) {
                            Label("Save to Photos", systemImage: "square.and.arrow.down")
                        }
                    }
                }
            } label: {
                Label("Share", systemImage: "square.and.arrow.up")
            }
        } else {
            Button(action: onShare) {
                Label("Share", systemImage: "square.and.arrow.up")
            }
        }
    }
}
