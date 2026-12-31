import SwiftUI

struct ReportVideoView: View {
    let video: FeedVideo
    let locked: Bool
    let hide: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(video.title).font(.headline)
                    Text(video.channelTitle)
                    Button("Hide from this profile", role: .destructive) {
                        hide()
                        dismiss()
                    }
                } footer: {
                    Text("Hiding a video removes it from this profile. The profile owner can unblock it in Settings.")
                }
                Section("Report to YouTube") {
                    if locked {
                        Text("Ask the profile owner to unlock ChannelNest to open YouTube and report this video.")
                    } else {
                        Text("Open the video on YouTube, choose More, then Report. Select a reason and submit it there. Your ChannelNest viewing limits do not apply on YouTube.")
                        if let url = URL(string: "https://www.youtube.com/watch?v=" + video.id) {
                            Link("Open video on YouTube", destination: url)
                        }
                        if let url = URL(string: "https://support.google.com/youtube/answer/2802027") {
                            Link("Reporting instructions", destination: url)
                        }
                        if let url = URL(string: "https://csensoft1.github.io/PersonalTube/support.html") {
                            Link("Contact ChannelNest support", destination: url)
                        }
                    }
                }
            }
            .navigationTitle("Report video")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
        }
    }
}
