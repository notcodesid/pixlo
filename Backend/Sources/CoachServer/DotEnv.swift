import Foundation

func loadDotEnv() {
    let cwd = FileManager.default.currentDirectoryPath
    for path in ["\(cwd)/.env", "\(cwd)/Backend/.env"] {
        guard let contents = try? String(contentsOfFile: path, encoding: .utf8) else { continue }
        for line in contents.split(whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty, !trimmed.hasPrefix("#") else { continue }
            let parts = trimmed.split(separator: "=", maxSplits: 1)
            guard parts.count == 2 else { continue }
            let key = String(parts[0]).trimmingCharacters(in: .whitespaces)
            var value = String(parts[1]).trimmingCharacters(in: .whitespaces)
            if value.count >= 2,
               (value.hasPrefix("\"") && value.hasSuffix("\"")) ||
               (value.hasPrefix("'") && value.hasSuffix("'")) {
                value.removeFirst()
                value.removeLast()
            }
            guard getenv(key) == nil else { continue }
            setenv(key, value, 0)
        }
    }
}
