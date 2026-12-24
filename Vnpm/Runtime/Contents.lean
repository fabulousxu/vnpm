import Vnpm.Archive.Contents
import Vnpm.Runtime.Archive
import Vnpm.Runtime.Digest
import Vnpm.Runtime.PackageOrder

namespace Vnpm.Runtime

open Vnpm.Archive.Contents

/-- Report order uses numeric English comparison, grouping paths by
    the first UTF-16 unit. Equal keys retain the original tar order. -/
def orderReport (node : String) (hs : List Vnpm.Archive.Tar.Header) (r : Report) :
    IO (Except String Report) := do
  if !r.files.any (fun f => Vnpm.Archive.PackageOrder.needed .report f.path) then return .ok r
  let ordered ← PackageOrder.order node .report (hs.map file) (·.path)
  return ordered.map fun files => {r with files}

def contents (pkg : Json) (data : ByteArray) (node : String := "") : IO (Except String Report) := do
  let raw ← Archive.gunzip data
  let hs ← match raw.bind headers with
    | .error msg => return .error msg
    | .ok hs => pure hs
  let sha1 := Binary.hex (← digest .sha1 data)
  let sri := (← measure .sha512 data).render
  orderReport node hs (report pkg data.size sha1 sri hs)

end Vnpm.Runtime
