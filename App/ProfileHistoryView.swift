import SwiftUI

@MainActor
struct ProfileHistoryView: View {
    @EnvironmentObject private var library: LibraryStore
    @State private var showCloud = false
    @State private var confirmClear = false

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                if library.history.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "film").font(.largeTitle).foregroundStyle(.secondary)
                        Text("还没有观看记录").font(.headline)
                        Text("播放影片后可在这里继续观看").font(.footnote).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 90)
                } else {
                    ForEach(library.history) { video in
                        ProfileHistoryRow(video: video)
                    }
                }
            }
        }
        .background(BrowseTheme.background)
        .navigationTitle("播放历史")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarHidden(false)
        .toolbar {
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                if !library.history.isEmpty {
                    Button("清空") { confirmClear = true }
                }
                Button("云历史") { showCloud = true }
            }
        }
        .alert("清空所有观看历史？", isPresented: $confirmClear) {
            Button("取消", role: .cancel) { }
            Button("清空", role: .destructive) { library.clearHistory() }
        }
        .sheet(isPresented: $showCloud) {
            NavigationStack {
                AccountLibraryView()
                    .navigationBarHidden(false)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("完成") { showCloud = false }
                        }
                    }
            }
        }
    }
}

@MainActor
private struct ProfileHistoryRow: View {
    let video: SavedVideo
    @EnvironmentObject private var library: LibraryStore

    var body: some View {
        HStack(spacing: 10) {
            NavigationLink(destination: DetailView(videoID: video.id)) {
                HStack(spacing: 12) {
                    PosterThumbnail(url: video.poster)
                        .frame(width: 54, height: 72)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                    VStack(alignment: .leading, spacing: 5) {
                        Text(video.title).font(.system(size: 16, weight: .semibold)).lineLimit(2)
                        if !video.episode.isEmpty {
                            Text(video.episode).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        if video.position.isFinite && video.position > 0 {
                            Text("已观看 \(Int(min(video.position, 86_400_000)) / 60) 分钟")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Text(video.updated, style: .date).font(.caption2).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button {
                library.removeHistory(video.id)
            } label: {
                Image(systemName: "trash").font(.system(size: 15)).foregroundStyle(.secondary)
                    .frame(width: 40, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("删除观看记录")
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 9)
        .background(Color(uiColor: .secondarySystemGroupedBackground))
        .overlay(alignment: .bottom) {
            Rectangle().fill(Color.primary.opacity(0.06)).frame(height: 0.5).padding(.leading, 81)
        }
    }
}