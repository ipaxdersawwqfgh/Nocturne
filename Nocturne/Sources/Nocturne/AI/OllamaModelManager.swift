import Foundation
import AppKit
import Combine

public final class OllamaModelManager: NSObject, ObservableObject, URLSessionDownloadDelegate {
    public static let shared = OllamaModelManager()
    
    @Published public var isOllamaRunning = false
    @Published public var isOllamaInstalled = false
    @Published public var installedModels: [String] = []
    
    // Model download properties
    @Published public var downloadProgress: Double = 0.0
    @Published public var downloadStatus = ""
    @Published public var isDownloading = false
    
    // Binary download properties
    @Published public var binaryDownloadProgress: Double = 0.0
    @Published public var binaryDownloadStatus = ""
    @Published public var isDownloadingBinary = false
    
    private var cancellables = Set<AnyCancellable>()
    private var downloadTask: URLSessionDataTask?
    private var binaryDownloadTask: URLSessionDownloadTask?
    private var serverProcess: Process?
    
    public struct OllamaModelInfo: Identifiable, Hashable {
        public var id: String { name }
        public let name: String
        public let displayName: String
        public let size: String
        public let description: String
    }
    
    public let recommendedModels = [
        OllamaModelInfo(name: "qwen3.5:4b", displayName: "Qwen 3.5 (4B)", size: "2.4 GB", description: "Latest small model. Fast and highly accurate."),
        OllamaModelInfo(name: "qwen2.5:3b", displayName: "Qwen 2.5 (3B)", size: "1.9 GB", description: "Recommended for Apple Silicon M1/M2/M3. Extremely smart and fast on Apple GPUs."),
        OllamaModelInfo(name: "qwen2.5:0.5b", displayName: "Qwen 2.5 (0.5B)", size: "397 MB", description: "Recommended for Intel Macs. Lightweight, low RAM usage, fast on standard CPUs."),
        OllamaModelInfo(name: "qwen2.5:7b", displayName: "Qwen 2.5 (7B)", size: "4.7 GB", description: "For powerful Macs with 16GB+ RAM. Extremely high quality reasoning.")
    ]
    
    public static var isAppleSilicon: Bool {
        #if arch(arm64)
        return true
        #else
        var isArm64 = 0
        var size = MemoryLayout<Int>.size
        let result = sysctlbyname("hw.optional.arm64", &isArm64, &size, nil, 0)
        return result == 0 && isArm64 == 1
        #endif
    }
    
    public var binURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return appSupport.appendingPathComponent("Nocturne/bin", isDirectory: true)
    }
    
    public var ollamaBinaryURL: URL {
        binURL.appendingPathComponent("ollama")
    }
    
    public var modelsURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return appSupport.appendingPathComponent("Nocturne/models", isDirectory: true)
    }
    
    private override init() {
        super.init()
        checkStatus()
        // Check periodically (every 8 seconds)
        Timer.publish(every: 8.0, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in
                self?.checkStatus()
            }
            .store(in: &cancellables)
            
        // Kill subprocess on terminate
        NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.serverProcess?.terminate()
        }
    }
    
    public func checkStatus() {
        // 1. Check if Ollama app exists on the system (global or internal)
        let fm = FileManager.default
        let appPaths = [
            "/Applications/Ollama.app",
            "\(fm.homeDirectoryForCurrentUser.path)/Applications/Ollama.app"
        ]
        let hasGlobal = appPaths.contains { fm.fileExists(atPath: $0) } || fm.fileExists(atPath: "/usr/local/bin/ollama")
        let hasInternal = fm.fileExists(atPath: ollamaBinaryURL.path)
        isOllamaInstalled = hasGlobal || hasInternal
        
        // 2. Ping Ollama API to see if it's running
        guard let url = URL(string: "http://127.0.0.1:11434/api/tags") else { return }
        
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 2.0
        
        URLSession.shared.dataTask(with: request) { [weak self] data, response, error in
            guard let self = self else { return }
            
            let running = (error == nil && (response as? HTTPURLResponse)?.statusCode == 200)
            
            var models: [String] = []
            if let data = data, running {
                if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let modelsArray = json["models"] as? [[String: Any]] {
                    models = modelsArray.compactMap { $0["name"] as? String }
                }
            }
            
            DispatchQueue.main.async {
                self.isOllamaRunning = running
                self.installedModels = models
                
                // Auto-launch internal Ollama if installed but not running
                if !running && fm.fileExists(atPath: self.ollamaBinaryURL.path) && SettingsStore.shared.aiEngine == .ollama {
                    self.launchOllama()
                }
            }
        }.resume()
    }
    
    public func launchOllama() {
        let fm = FileManager.default
        let possiblePaths = [
            "/Applications/Ollama.app",
            "\(fm.homeDirectoryForCurrentUser.path)/Applications/Ollama.app"
        ]
        
        for path in possiblePaths {
            if fm.fileExists(atPath: path) {
                let url = URL(fileURLWithPath: path)
                let config = NSWorkspace.OpenConfiguration()
                NSWorkspace.shared.openApplication(at: url, configuration: config) { _, _ in
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                        self.checkStatus()
                    }
                }
                return
            }
        }
        
        // If global Ollama app doesn't exist, check if our internal binary exists
        if fm.fileExists(atPath: ollamaBinaryURL.path) {
            if isOllamaRunning { return }
            
            try? fm.createDirectory(at: modelsURL, withIntermediateDirectories: true)
            
            let process = Process()
            process.executableURL = ollamaBinaryURL
            process.arguments = ["serve"]
            
            var env = ProcessInfo.processInfo.environment
            env["OLLAMA_MODELS"] = modelsURL.path
            env["OLLAMA_HOST"] = "127.0.0.1:11434"
            process.environment = env
            
            process.standardOutput = Pipe()
            process.standardError = Pipe()
            
            do {
                try process.run()
                self.serverProcess = process
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                    self.checkStatus()
                }
            } catch {
                print("Failed to run local Ollama process: \(error)")
            }
        }
    }
    
    public func isModelInstalled(_ name: String) -> Bool {
        let cleanName = name.contains(":") ? name : "\(name):latest"
        return installedModels.contains { model in
            let cleanModel = model.contains(":") ? model : "\(model):latest"
            return cleanModel == cleanName || model == name
        }
    }
    
    public func downloadModel(_ name: String) {
        guard !isDownloading else { return }
        guard let url = URL(string: "http://127.0.0.1:11434/api/pull") else { return }
        
        isDownloading = true
        downloadProgress = 0.0
        downloadStatus = L.string("Starting download...")
        
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        
        let payload: [String: Any] = ["name": name, "stream": true]
        guard let httpBody = try? JSONSerialization.data(withJSONObject: payload) else {
            isDownloading = false
            return
        }
        request.httpBody = httpBody
        
        let session = URLSession(configuration: .default, delegate: OllamaDownloadDelegate { [weak self] progress, status in
            DispatchQueue.main.async {
                if let self = self {
                    self.downloadProgress = progress
                    self.downloadStatus = status
                }
            }
        } completion: { [weak self] success, error in
            DispatchQueue.main.async {
                if let self = self {
                    self.isDownloading = false
                    self.downloadProgress = success ? 1.0 : 0.0
                    self.downloadStatus = success ? L.string("Successfully installed!") : (error ?? L.string("Failed to install"))
                    self.checkStatus()
                    
                    if success {
                        SettingsStore.shared.ollamaModel = name
                    }
                }
            }
        }, delegateQueue: nil)
        
        downloadTask = session.dataTask(with: request)
        downloadTask?.resume()
    }
    
    public func cancelDownload() {
        downloadTask?.cancel()
        downloadTask = nil
        isDownloading = false
        downloadProgress = 0.0
        downloadStatus = L.string("Canceled")
    }
    
    // MARK: - Binary Downloader
    
    public func downloadOllamaBinary() {
        guard !isDownloadingBinary else { return }
        guard let url = URL(string: "https://ollama.com/download/Ollama-darwin.zip") else { return }
        
        isDownloadingBinary = true
        binaryDownloadProgress = 0.0
        binaryDownloadStatus = L.string("Starting download...")
        
        let session = URLSession(configuration: .default, delegate: self, delegateQueue: nil)
        binaryDownloadTask = session.downloadTask(with: url)
        binaryDownloadTask?.resume()
    }
    
    public func cancelBinaryDownload() {
        binaryDownloadTask?.cancel()
        binaryDownloadTask = nil
        isDownloadingBinary = false
        binaryDownloadProgress = 0.0
        binaryDownloadStatus = L.string("Canceled")
    }
    
    // MARK: - URLSessionDownloadDelegate
    
    public func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard totalBytesExpectedToWrite > 0 else { return }
        let progress = Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)
        DispatchQueue.main.async {
            self.binaryDownloadProgress = progress
            let mbDone = String(format: "%.1f", Double(totalBytesWritten) / (1024 * 1024))
            let mbTotal = String(format: "%.1f", Double(totalBytesExpectedToWrite) / (1024 * 1024))
            self.binaryDownloadStatus = "\(L.string("Downloading:")) \(mbDone) MB / \(mbTotal) MB"
        }
    }
    
    public func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        let fm = FileManager.default
        let tempZip = fm.temporaryDirectory.appendingPathComponent("Ollama-darwin.zip")
        let tempExtractDir = fm.temporaryDirectory.appendingPathComponent("OllamaExtract")
        
        do {
            try? fm.removeItem(at: tempZip)
            try? fm.removeItem(at: tempExtractDir)
            
            try fm.moveItem(at: location, to: tempZip)
            try fm.createDirectory(at: tempExtractDir, withIntermediateDirectories: true)
            
            DispatchQueue.main.async {
                self.binaryDownloadStatus = L.string("Extracting...")
            }
            
            let unzipProcess = Process()
            unzipProcess.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
            unzipProcess.arguments = ["-q", tempZip.path, "-d", tempExtractDir.path]
            try unzipProcess.run()
            unzipProcess.waitUntilExit()
            
            guard unzipProcess.terminationStatus == 0 else {
                throw NSError(domain: "UnzipError", code: Int(unzipProcess.terminationStatus))
            }
            
            let resourcesURL = tempExtractDir.appendingPathComponent("Ollama.app/Contents/Resources")
            
            try? fm.removeItem(at: binURL)
            try fm.createDirectory(at: binURL, withIntermediateDirectories: true)
            
            let items = try fm.contentsOfDirectory(at: resourcesURL, includingPropertiesForKeys: nil)
            for item in items {
                let target = binURL.appendingPathComponent(item.lastPathComponent)
                try fm.copyItem(at: item, to: target)
            }
            
            let binaries = ["ollama", "llama-server", "llama-quantize"]
            for binary in binaries {
                let binaryPath = binURL.appendingPathComponent(binary).path
                if fm.fileExists(atPath: binaryPath) {
                    try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: binaryPath)
                }
            }
            
            try? fm.removeItem(at: tempZip)
            try? fm.removeItem(at: tempExtractDir)
            
            DispatchQueue.main.async {
                self.isDownloadingBinary = false
                self.binaryDownloadProgress = 1.0
                self.binaryDownloadStatus = L.string("Successfully installed!")
                self.checkStatus()
                self.launchOllama()
            }
        } catch {
            print("Failed to unzip or copy Ollama binary: \(error)")
            try? fm.removeItem(at: tempZip)
            try? fm.removeItem(at: tempExtractDir)
            
            DispatchQueue.main.async {
                self.isDownloadingBinary = false
                self.binaryDownloadProgress = 0.0
                self.binaryDownloadStatus = String(format: L.string("Failed to install: %@"), error.localizedDescription)
            }
        }
    }
    
    public func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error = error {
            DispatchQueue.main.async {
                self.isDownloadingBinary = false
                self.binaryDownloadProgress = 0.0
                self.binaryDownloadStatus = String(format: L.string("Failed to install: %@"), error.localizedDescription)
            }
        }
    }
}

// Delegate to handle streaming JSON line-by-line from Ollama pulling API
private class OllamaDownloadDelegate: NSObject, URLSessionDataDelegate {
    let onProgress: (Double, String) -> Void
    let onComplete: (Bool, String?) -> Void
    private var buffer = Data()
    
    init(onProgress: @escaping (Double, String) -> Void, completion: @escaping (Bool, String?) -> Void) {
        self.onProgress = onProgress
        self.onComplete = completion
    }
    
    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        buffer.append(data)
        
        while let newlineIndex = buffer.firstIndex(of: UInt8(10)) {
            let lineData = buffer.subdata(in: 0..<newlineIndex)
            buffer.removeSubrange(0...newlineIndex)
            
            if let line = String(data: lineData, encoding: .utf8), !line.trimmingCharacters(in: .whitespaces).isEmpty {
                parsePullProgressLine(line)
            }
        }
    }
    
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error = error {
            onComplete(false, error.localizedDescription)
        } else {
            onComplete(true, nil)
        }
    }
    
    private func parsePullProgressLine(_ jsonString: String) {
        guard let data = jsonString.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        
        let status = json["status"] as? String ?? ""
        let completed = json["completed"] as? Double ?? 0.0
        let total = json["total"] as? Double ?? 0.0
        
        if total > 0 {
            let percentage = completed / total
            let mbCompleted = String(format: "%.1f", completed / (1024 * 1024))
            let mbTotal = String(format: "%.1f", total / (1024 * 1024))
            let statusString = "\(L.string("Downloading:")) \(mbCompleted) MB / \(mbTotal) MB"
            onProgress(percentage, statusString)
        } else if !status.isEmpty {
            onProgress(0.0, L.string(status))
        }
    }
}
