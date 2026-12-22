import Vnpm.Runtime.Api
import Vnpm.Runtime.ApiExecJob

def main (args : List String) : IO UInt32 :=
  if args == ["--calls"] then Vnpm.Runtime.ApiChannel.calls Vnpm.Runtime.Api.dispatch
  else if args == ["--session"] then Vnpm.Runtime.ApiChannel.main Vnpm.Runtime.ApiExecJob.handle
  else if args == ["--binary"] then Vnpm.Runtime.ApiWire.main else Vnpm.Runtime.Api.main
