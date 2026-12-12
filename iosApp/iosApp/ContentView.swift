// Copyright (C) 2026 Kingkor Roy Tirtho and Spotube Contributors
//
// This program is free software: you can redistribute it and/or modify
// it under the terms of the GNU Affero General Public License as published by
// the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version.
//
// This program is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY; without even the implied warranty of
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
// GNU Affero General Public License for more details.
//
// You should have received a copy of the GNU Affero General Public License
// along with this program.  If not, see <https://www.gnu.org/licenses/>.

import UIKit
import SwiftUI
import ComposeApp

struct ComposeView: UIViewControllerRepresentable {
    let openPodcasts: () -> Void
    func makeUIViewController(context: Context) -> UIViewController {
        MainViewControllerKt.MainViewController(openPodcasts: openPodcasts)
    }

    func updateUIViewController(_ uiViewController: UIViewController, context: Context) {}
}

struct ContentView: View {
    @State private var podcastsVisible = false
    var body: some View {
        ComposeView(openPodcasts: { podcastsVisible = true }).ignoresSafeArea(.container)
            .sheet(isPresented: $podcastsVisible) { PodcastLibraryView() }
    }
}



