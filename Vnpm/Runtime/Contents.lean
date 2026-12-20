import Vnpm.Archive.Contents
import Vnpm.Runtime.Archive
import Vnpm.Runtime.Digest

namespace Vnpm.Runtime

open Vnpm.Archive.Contents

def contents (pkg : Json) (data : ByteArray) : IO (Except String Report) := do
  let raw ← Archive.gunzip data
  let hs ← match raw.bind headers with
    | .error msg => return .error msg
    | .ok hs => pure hs
  let sha1 := Binary.hex (← digest .sha1 data)
  let sri := (← measure .sha512 data).render
  return .ok (report pkg data.size sha1 sri hs)

end Vnpm.Runtime
