import Vnpm.Install.Retention
import Vnpm.Runtime.BinLinks

namespace Vnpm.Runtime.Retention

open Config Graph Install

abbrev Saved := Array (String × String)

def hold (tx : Transaction.Session) (t : Tree) (children : List Node) : IO Saved := do
  let mut saved := #[]
  for n in children do
    let paths := n.location :: (Command.binFiles t n).map (Path.relative tx.root.toString ·.1)
    for rel in paths do
      unless BinLinks.safe rel do throw (IO.userError s!"Unsafe retained package: {rel}")
      if !(← Transaction.parents tx.root rel) then continue
      let some kind ← Transaction.kind (tx.root / rel) | continue
      if rel == n.location then
        let expected := if n.isLink then IO.FS.FileType.symlink else .dir
        unless kind == expected do throw (IO.userError s!"Retained package changed: {rel}")
      else if kind == .dir then throw (IO.userError s!"Unsafe retained executable: {rel}")
      let temporary ← tx.fresh
      tx.apply (.move rel temporary)
      saved := saved.push (temporary, rel)
  return saved

def restore (tx : Transaction.Session) (saved : Saved) : IO Unit := do
  for (temporary, rel) in saved do tx.publish temporary rel

end Vnpm.Runtime.Retention
