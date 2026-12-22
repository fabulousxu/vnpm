import Vnpm.Api.DiffFormat
import Vnpm.Api.DiffFiles

namespace Vnpm.Api.DiffCompare

structure Job where
  opts : Diff.Options
  filters : List Diff.Filter
  before : String
  after : String
  left : ByteArray
  right : ByteArray

/-- Both tarballs travel in one bounded frame. Require the two stated
    byte counts to account for every byte in that frame before decoding. -/
def split (m n : Nat) (bytes : ByteArray) : Except Error (ByteArray × ByteArray) :=
  if m + n = bytes.size then
    .ok (bytes.extract 0 m,bytes.extract m bytes.size)
  else .error invalid

def read (bytes : ByteArray) : Json → Except Error Job
  | .arr [flags,paths,.arr [.str a,.str m],.arr [.str b,.str n]] => do
    let some l := m.toNat? | throw invalid
    let some r := n.toNat? | throw invalid
    let (left,right) ← split l r bytes
    return ⟨← DiffFormat.options flags,← DiffFiles.rules paths,a,b,left,right⟩
  | _ => .error invalid

def untar (filters : List Diff.Filter) (raw : Except String ByteArray) : Except Error Diff.Index :=
  (raw.bind (DiffFiles.index filters)).mapError fun msg => {code := "EDIFFUNTAR",message := msg}

def finish (j : Job) (a b : Diff.Index) : Wire.Reply :=
  match Diff.format j.opts j.before j.after (Diff.pairs a b) with
  | .error message => .error {code := "EDIFF",message}
  | .ok patch => .ok {metadata := .str patch}

/-- A failure in the first archive must prevent work on the second.
    The IO interface supplies only bounded decompression. -/
def run [Monad m] (decode : ByteArray → m (Except String ByteArray)) (j : Job) :
    m Wire.Reply := do
  match untar j.filters (← decode j.left) with
  | .error e => return .error e
  | .ok a =>
    match untar j.filters (← decode j.right) with
    | .error e => return .error e
    | .ok b => return finish j a b

end Vnpm.Api.DiffCompare
