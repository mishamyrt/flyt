import Foundation
import Testing
@testable import Flyt

@MainActor
struct TimerServerTests {
    @Test(.timeLimit(.minutes(1)))
    func servesTimerAndSynchronizesControls() async throws {
        let suite = "FlytServerTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let model = TimerModel(defaults: defaults)
        let server = TimerServer(model: model, defaults: defaults, port: .any)
        defer {
            server.stop()
            defaults.removePersistentDomain(forName: suite)
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 2
        let client = URLSession(configuration: configuration)
        defer { client.invalidateAndCancel() }

        #expect(!server.enabled)
        #expect(server.status == .off)
        server.setEnabled(true)
        #expect(defaults.bool(forKey: "serverEnabled"))
        for _ in 0..<100 {
            if case .listening = server.status { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        let url = try #require(server.url(host: "127.0.0.1"))
        let (page, response) = try await client.data(from: url)
        #expect((response as? HTTPURLResponse)?.statusCode == 200)
        #expect(String(decoding: page, as: UTF8.self).contains("manifest.webmanifest"))
        let (_, manifest) = try await client.data(from: url.appending(path: "manifest.webmanifest"))
        #expect((manifest as? HTTPURLResponse)?.statusCode == 200)

        func state() async throws -> [String: Any] {
            let (body, response) = try await client.data(from: url.appending(path: "state"))
            #expect((response as? HTTPURLResponse)?.statusCode == 200)
            return try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
        }

        model.preferences.flowName = "Writing"
        model.preferences.theme = .dark
        model.toggle()
        let running = try await state()
        #expect(running["running"] as? Bool == true)
        #expect(running["title"] as? String == "Writing")
        #expect(running["theme"] as? String == "dark")

        var pause = URLRequest(url: url.appending(path: "pause"))
        pause.httpMethod = "POST"
        let (_, rejected) = try await client.data(for: pause)
        #expect((rejected as? HTTPURLResponse)?.statusCode == 404)
        #expect(model.session.deadline != nil)

        pause.setValue("1", forHTTPHeaderField: "X-Flyt-Control")
        for _ in 0..<2 {
            let (_, response) = try await client.data(for: pause)
            #expect((response as? HTTPURLResponse)?.statusCode == 200)
            #expect(model.session.deadline == nil)
        }
        #expect(try await state()["running"] as? Bool == false)

        var resume = URLRequest(url: url.appending(path: "start"))
        resume.httpMethod = "POST"
        resume.setValue("1", forHTTPHeaderField: "X-Flyt-Control")
        let (_, resumed) = try await client.data(for: resume)
        #expect((resumed as? HTTPURLResponse)?.statusCode == 200)
        #expect(model.session.deadline != nil)
        model.step(forward: true)
        #expect(try await state()["phase"] as? String == "rest")

        let unauthorized = try #require(URL(string: "/state", relativeTo: url)?.absoluteURL)
        let (_, denied) = try await client.data(from: unauthorized)
        #expect((denied as? HTTPURLResponse)?.statusCode == 404)

        server.setEnabled(false)
        #expect(!defaults.bool(forKey: "serverEnabled"))
        #expect(server.status == .off)
        #expect(server.url(host: "127.0.0.1") == nil)
        await #expect(throws: URLError.self) {
            try await client.data(from: url)
        }
    }
}
