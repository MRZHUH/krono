import KronoCore
import Foundation

if CommandLine.arguments.contains("--mcp") {
    let dbPath = HistoryStore.defaultDatabaseURL().path
    let server = MCPServer(databasePath: dbPath)
    server.runStdio()
    exit(0)
} else {
    KronoApp.main()
}
