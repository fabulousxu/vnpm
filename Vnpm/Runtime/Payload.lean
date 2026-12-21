namespace Vnpm.Runtime.Payload

@[extern "vnpm_payload_open"]
private opaque openRaw (data : @& ByteArray) : IO UInt32

@[extern "vnpm_payload_close"]
private opaque closeRaw (token : UInt32) : IO UInt32

/-- The native API returns fd + 1 and reserves zero for failure. -/
def path? (pid token : UInt32) : Option String :=
  if token.toNat = 0 then none else some s!"/proc/{pid}/fd/{token.toNat - 1}"

/-- The descriptor never crosses exec. curl reopens it read-only via
    procfs, while this process holds it alive. Nothing in argv, the
    environment or a project-controlled temporary directory contains data. -/
def withBody (data : Option ByteArray) (run : Option String → IO α) : IO α := do
  let some bytes := data | return ← run none
  let token ← openRaw bytes
  let some file := path? (← IO.Process.getPID) token |
    throw (IO.userError "Cannot allocate anonymous request body")
  try
    run (some file)
  finally
    if (← closeRaw token) == 0 then throw (IO.userError "Cannot release request body")

end Vnpm.Runtime.Payload
