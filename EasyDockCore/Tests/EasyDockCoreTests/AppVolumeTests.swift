import Foundation
import GRDB
import Testing
@testable import EasyDockCore

@Suite struct AppVolumeTests {
    @Test func gainRunsFromSilenceToFullAndOnlyRises() {
        #expect(AppVolume.gain(forLevel: 0) == 0)
        #expect(AppVolume.gain(forLevel: 1) == 1)
        var previous: Float = -1
        for step in 0...100 {
            let gain = AppVolume.gain(forLevel: Double(step) / 100)
            #expect(gain > previous)
            previous = gain
        }
    }

    @Test func halfTheSliderIsAboutEighteenDecibelsQuieter() {
        let decibels = 20 * log10(Double(AppVolume.gain(forLevel: 0.5)))
        #expect(abs(decibels - -18.06) < 0.1)
    }

    @Test func levelsOutsideTheSliderAreClamped() {
        #expect(AppVolume(level: 1.7, muted: false).level == 1)
        #expect(AppVolume(level: -0.2, muted: false).level == 0)
        #expect(AppVolume.gain(forLevel: 3) == 1)
    }

    @Test func mutedIsSilentAndKeepsTheSlider() {
        let volume = AppVolume(level: 0.6, muted: true)
        #expect(volume.gain == 0)
        #expect(volume.level == 0.6)
        #expect(!volume.isFull)
    }

    @Test func onlyFullAndUnmutedCountsAsFull() {
        #expect(AppVolume.full.isFull)
        #expect(!AppVolume(level: 1, muted: true).isFull)
        #expect(!AppVolume(level: 0.99, muted: false).isFull)
    }

    // MARK: - Store

    private func makeStore() throws -> AppVolumeStore {
        AppVolumeStore(dbQueue: try AppDatabase(inMemory: DatabaseQueue()).dbQueue)
    }

    @Test func storedVolumesComeBack() throws {
        let store = try makeStore()
        #expect(try store.all().isEmpty)
        try store.set(AppVolume(level: 0.4, muted: false), for: "com.example.music")
        try store.set(AppVolume(level: 1, muted: true), for: "com.example.chat")
        #expect(try store.all() == [
            "com.example.music": AppVolume(level: 0.4, muted: false),
            "com.example.chat": AppVolume(level: 1, muted: true),
        ])
    }

    @Test func aNewVolumeReplacesTheOldOne() throws {
        let store = try makeStore()
        try store.set(AppVolume(level: 0.4, muted: false), for: "com.example.music")
        try store.set(AppVolume(level: 0.7, muted: true), for: "com.example.music")
        #expect(try store.all() == ["com.example.music": AppVolume(level: 0.7, muted: true)])
    }

    @Test func fullVolumeRemovesTheRow() throws {
        let store = try makeStore()
        try store.set(AppVolume(level: 0.4, muted: false), for: "com.example.music")
        try store.set(.full, for: "com.example.music")
        #expect(try store.all().isEmpty)
    }

    @Test func removeAllForgetsEveryApp() throws {
        let store = try makeStore()
        try store.set(AppVolume(level: 0.4, muted: false), for: "com.example.music")
        try store.set(AppVolume(level: 0.2, muted: false), for: "com.example.chat")
        try store.removeAll()
        #expect(try store.all().isEmpty)
    }

    @Test func pausedIsOffUntilSetAndKeepsTheVolumes() throws {
        let store = try makeStore()
        #expect(try store.isPaused() == false)
        try store.set(AppVolume(level: 0.4, muted: false), for: "com.example.music")
        try store.setPaused(true)
        #expect(try store.isPaused())
        #expect(try store.all().count == 1)
        try store.setPaused(false)
        #expect(try store.isPaused() == false)
    }
}
