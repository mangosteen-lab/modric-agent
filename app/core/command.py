from enum import IntEnum


class EScriptType(IntEnum):
    BAT        = 1
    PYTHON     = 2
    SHELL      = 3
    POWERSHELL = 4
    NODE       = 5   # JavaScript via node
    RUBY       = 6
    PERL       = 7
    GO         = 8   # go run
    # OS-aware shell: resolves to BAT on Windows, SHELL elsewhere. Lets a caller run a
    # command without knowing the machine's OS (see CRunScriptCommand._effective_type).
    AUTO       = 9

class ECommandStatus(IntEnum):
    WAITING    = 1
    RUNNING    = 2
    COMPLETED  = 3
    TERMINATED = 4
    FAILED     = 5
