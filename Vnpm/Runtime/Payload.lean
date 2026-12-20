namespace Vnpm.Runtime.Payload

@[extern "vnpm_payload_open"]
private opaque openRaw (data : @& ByteArray) : IO UInt32

@[extern "vnpm_payload_close"]
private opaque closeRaw (token : UInt32) : IO UInt32

/-- The descriptor never crosses exec. curl reopens it read-only via
    procfs, while this process holds it alive. Nothing in argv, the
    environment or a project-controlled temporary directory contains data. -/
def withBody (data : Option ByteArray) (run : Option String → IO α) : IO α := do
  let some bytes := data | return ← run none
  let token ← openRaw bytes
  if token == 0 then throw (IO.userError "Cannot allocate anonymous request body")
  try
    run (some s!"/proc/{← IO.Process.getPID}/fd/{token.toNat - 1}")
  finally
    if (← closeRaw token) == 0 then throw (IO.userError "Cannot release request body")

end Vnpm.Runtime.Payload
