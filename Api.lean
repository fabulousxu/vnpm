import Vnpm.Runtime.Api
import Vnpm.Runtime.ApiExecJob

def main (args : List String) : IO UInt32 :=
  if args == ["--arb-calls"] then
    Vnpm.Runtime.ApiChannel.calls fun name data => pure (Vnpm.Api.ArbPure.dispatch name data)
  else if args == ["--config-calls"] then
    Vnpm.Runtime.ApiChannel.calls fun name data => pure (Vnpm.Api.ConfigPure.dispatch name data)
  else if args == ["--exec-calls"] then
    Vnpm.Runtime.ApiChannel.calls fun name data => pure (Vnpm.Api.ExecPure.dispatch name data)
  else if args == ["--calls"] then Vnpm.Runtime.ApiChannel.calls Vnpm.Runtime.Api.dispatch
  else if args == ["--session"] then Vnpm.Runtime.ApiChannel.main Vnpm.Runtime.ApiExecJob.handle
  else if args == ["--binary"] then Vnpm.Runtime.ApiWire.main else Vnpm.Runtime.Api.main
