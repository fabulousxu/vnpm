import Vnpm.Runtime.Api

def main (args : List String) : IO UInt32 :=
  if args == ["--binary"] then Vnpm.Runtime.ApiWire.main else Vnpm.Runtime.Api.main
