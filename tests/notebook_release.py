"""A percent-script that stops being a notebook is released by the Markdown cell renderer."""

import sys
import time
from pathlib import Path

import pynvim

project = Path(sys.argv[1]).resolve()
path = project / "becomes-script.py"
path.write_text("# %% [markdown]\n# # Title\n\n# %%\nx = 1\n")
n = pynvim.attach(
    "child", argv=["nvim", "--embed", "--headless", "-n", "-i", "NONE", str(path)]
)


def wait(check, what):
    end = time.monotonic() + 15
    while time.monotonic() < end:
        if check():
            return
        time.sleep(0.05)
    raise AssertionError(what)


def settle():
    # The renderer debounces its own events by 40 ms; let any pending update run.
    n.exec_lua("vim.wait(300, function() return false end)")


try:
    ns = n.api.create_namespace("python-notebook-markdown")
    wait(lambda: n.current.buffer.options["filetype"] == "python", "filetype")
    wait(lambda: n.current.window.options["conceallevel"] == 2, "notebook rendering")
    n.current.buffer[:] = ["x = 1", "y = 2"]
    n.command("write")
    n.command("edit")
    settle()
    assert n.current.window.options["conceallevel"] == 0, "notebook level kept"
    assert not n.api.buf_get_extmarks(0, ns, 0, -1, {}), "notebook marks kept"
    # A released script owns its window options again: nothing resets them on
    # the next cursor move or window event.
    n.command("setlocal conceallevel=1 concealcursor=n")
    n.current.window.cursor = (2, 0)
    n.command("doautocmd CursorMoved")
    n.command("doautocmd BufWinEnter")
    n.exec_lua("require('custom.python.markdown').update()")
    settle()
    assert n.current.window.options["conceallevel"] == 1, n.current.window.options[
        "conceallevel"
    ]
    assert n.current.window.options["concealcursor"] == "n"
    # And it is picked up again when it becomes a notebook once more.
    n.current.buffer[:] = ["# %% [markdown]", "# # Again", "", "# %%", "x = 1"]
    n.command("write")
    n.command("edit")
    wait(lambda: n.current.window.options["conceallevel"] == 2, "notebook again")
    print("Notebook release checks passed")
finally:
    n.close()
    path.unlink(missing_ok=True)
