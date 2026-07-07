import os
import shutil
import subprocess
import sys
import tempfile
import threading
import time

from app.core.command import EScriptType

# Coalesce output before sending: a chatty build emits thousands of lines; one
# ws.send per line floods the connection (and the server's per-chunk persist),
# which can stall keepalive pings. Flush on size or a short interval instead.
_LOG_FLUSH_BYTES = 16384
_LOG_FLUSH_SECONDS = 0.5

# Conventional shell exit code for "command not found" — reported when the script's
# interpreter is not installed on this machine.
_INTERPRETER_MISSING = 127


def _bash_or_sh() -> str:
    """Prefer bash; fall back to POSIX sh on minimal images that lack bash."""
    return shutil.which("bash") or "sh"


EXT_MAP = {
    EScriptType.BAT:        ".bat",
    EScriptType.PYTHON:     ".py",
    EScriptType.SHELL:      ".sh",
    EScriptType.POWERSHELL: ".ps1",
    EScriptType.NODE:       ".js",
    EScriptType.RUBY:       ".rb",
    EScriptType.PERL:       ".pl",
    EScriptType.GO:         ".go",
}

CMD_MAP = {
    EScriptType.BAT:        lambda f: [f],
    EScriptType.PYTHON:     lambda f: [sys.executable, f],
    EScriptType.SHELL:      lambda f: [_bash_or_sh(), f],
    EScriptType.POWERSHELL: lambda f: ["powershell", "-ExecutionPolicy", "Bypass", "-File", f],
    EScriptType.NODE:       lambda f: ["node", f],
    EScriptType.RUBY:       lambda f: ["ruby", f],
    EScriptType.PERL:       lambda f: ["perl", f],
    EScriptType.GO:         lambda f: ["go", "run", f],
}


class CRunScriptCommand:

    def __init__(self, command_id: str, script_type: int,
                 script_content: str, args: list, timeout: int,
                 log_callback):
        self.command_id     = command_id
        self.script_type    = EScriptType(script_type)
        self.script_content = script_content
        self.args           = args
        self.timeout        = timeout
        self._log_callback  = log_callback
        self._process: subprocess.Popen | None = None
        self._killed        = False
        # Set only when we kill the process because it ran past `timeout`, so the
        # COMMAND_DONE can distinguish a timeout from a manual KILL (both exit -1).
        self.timed_out      = False

    def _effective_type(self) -> EScriptType:
        """Resolve AUTO to a concrete type based on this machine's OS."""
        if self.script_type is EScriptType.AUTO:
            return EScriptType.BAT if os.name == "nt" else EScriptType.SHELL
        return self.script_type

    def run(self) -> int:
        stype = self._effective_type()
        ext = EXT_MAP[stype]
        with tempfile.NamedTemporaryFile(suffix=ext, delete=False,
                                         mode="w", encoding="utf-8") as f:
            f.write(self.script_content)
            script_path = f.name

        try:
            cmd = CMD_MAP[stype](script_path) + list(self.args)
            try:
                self._process = subprocess.Popen(
                    cmd,
                    stdout=subprocess.PIPE,
                    stderr=subprocess.STDOUT,
                    text=True,
                    encoding="utf-8",
                    errors="replace",
                )
            except FileNotFoundError:
                # Interpreter isn't installed — surface a clear, actionable message
                # instead of a raw traceback so the caller can react (e.g. install it).
                self._log_callback(
                    f"Interpreter '{cmd[0]}' is not installed on this machine "
                    f"(script type {stype.name}).\n", 0)
                return _INTERPRETER_MISSING
            offset = 0

            def stream_output():
                nonlocal offset
                if not self._process or not self._process.stdout:
                    return
                buf: list[str] = []
                buf_len = 0
                last_flush = time.monotonic()

                def flush():
                    nonlocal buf, buf_len, offset, last_flush
                    if not buf:
                        return
                    data = "".join(buf)
                    self._log_callback(data, offset)
                    offset += len(data.encode("utf-8"))
                    buf = []
                    buf_len = 0
                    last_flush = time.monotonic()

                for line in self._process.stdout:
                    buf.append(line)
                    buf_len += len(line)
                    if buf_len >= _LOG_FLUSH_BYTES or (time.monotonic() - last_flush) >= _LOG_FLUSH_SECONDS:
                        flush()
                flush()

            stream_thread = threading.Thread(target=stream_output, daemon=True)
            stream_thread.start()
            try:
                self._process.wait(timeout=self.timeout)
            except subprocess.TimeoutExpired:
                self.timed_out = True
                self.kill()
                self._process.wait()
            stream_thread.join(timeout=1)
            return self._process.returncode if not self._killed else -1
        finally:
            try:
                os.unlink(script_path)
            except OSError:
                pass

    def kill(self):
        self._killed = True
        if self._process:
            try:
                self._process.kill()
            except Exception:
                pass
