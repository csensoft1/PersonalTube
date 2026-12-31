//
//  SelectProfilesSheet.swift
//  Personal Tube
//
//  Created by Senthil Kumar Chandrasekaran on 1/16/26.
//

import SwiftUI
import UniformTypeIdentifiers

struct SelectProfilesSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var vm = ProfilesVM()

    @State private var importing = false
    @State private var adding = false
    let onSelect: (Profile) -> Void

    var body: some View {
        NavigationStack {
            List {
                if let err = vm.loadError {
                    Text("Error: \(err)").foregroundStyle(.red)
                }

                Button("Import profile from Files", systemImage: "square.and.arrow.down") { importing = true }
                Section("Profiles") {
                    ForEach(vm.profiles) { p in
                        Button {
                            onSelect(p)
                            dismiss()
                        } label: {
                            HStack {
                                let style = ViewingPreferences.read(p.id)
                                ProfileIcon(preferences: style)
                                Text(p.name)
                                Spacer()
                                if p.isKid {
                                    Text("Kid").font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Select Profile")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Add Profile") { adding = true }
                }
                ToolbarItem(placement: .topBarLeading) {
                    Button("Close") { dismiss() }
                }
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
                Task {
                    do {
                        let archive = try ProfileArchive.read(result.get())
                        try await archive.createCopy()
                        await vm.load()
                    } catch { vm.loadError = error.localizedDescription }
                }
            }
            .sheet(isPresented: $adding) {
                AddProfileLoaderView { Task { await vm.load() } }
            }
            .task { await vm.load() }
        }
    }
}

