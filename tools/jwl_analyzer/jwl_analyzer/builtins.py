"""Names of common built-in cmdlets. A function with one of these names shadows the cmdlet."""

COMMON_CMDLETS = frozenset(
    {
        "new-object", "write-host", "write-output", "write-error", "write-warning", "write-verbose", "out-null", "out-file",
        "get-date", "start-sleep", "get-process", "stop-process", "start-process", "get-content", "set-content", "add-content",
        "test-path", "join-path", "split-path", "get-item", "get-childitem", "remove-item", "copy-item", "move-item", "new-item",
        "get-command", "get-member", "select-object", "where-object", "foreach-object", "sort-object", "measure-object",
        "convertto-json", "convertfrom-json", "invoke-webrequest", "invoke-restmethod", "invoke-expression", "invoke-command",
        "get-service", "start-job", "wait-job", "receive-job", "register-objectevent", "unregister-event", "add-type",
        "import-module", "get-variable", "set-variable", "get-itemproperty", "set-itemproperty", "get-random", "get-host",
    }
)
