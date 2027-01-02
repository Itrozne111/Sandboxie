# Console start under full load

A boxed console program asks SbieSvc for its console: the GUI proxy starts a helper (`SbieSvc.exe ..._GuiProxy_Console`)
and waits until that has one. The proxy allowed 20 seconds, the program gave up after 10. On a fully loaded PC a helper
that needed more than 10 seconds cost the program its console, logged as SBIE2203 (`MsgId: 3`, `00000102`) and
SBIE2205 `ConsoleInit (C0000080)`. After 20 seconds the proxy forgot the helper, which then ran on forever.

- The service allows the helper 60 seconds, stops waiting at once if it exits, and ends it on failure.
- The program waits 70 seconds for this request; the other GUI proxy requests keep their 10.
- Starting a proxy had the same mismatch (program 10 seconds, service 15): the program now waits 20.

Reproduce: suspend the helper of a boxed `cmd.exe` for 13 seconds (program loses its console) or 25 (helper stays).
