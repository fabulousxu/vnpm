import Vnpm.Install.Materialize
import Vnpm.Data.Utf8

namespace Vnpm.Install.BinLinks

open Graph Config

structure Entry where
  destination : String
  script : String
  target : String
  deriving Repr, BEq

def safe (rel : String) : Bool :=
  Archive.safePath (rel.splitOn "/") && !(rel.splitOn "/").any (·.toLower == ".git")

/-- The symlink text refers to the installation path, whereas chmod and
    shebang repair use the (possibly different) physical package path. -/
def entries (root : String) (t : Tree) (n : Node) : List Entry := Id.run do
  let some base := Command.binRoot t n | return []
  return (Package.bins n.pkg).map fun (key, file) =>
    ⟨Path.relative root (Path.absolute base key), Path.relative root (Path.absolute n.realpath file),
      Path.relative base (Path.absolute n.path file)⟩

/-- bin-links reserves the destination before checking the source. Thus a
    missing first contender still excludes later contenders. -/
def choose (seen : Std.HashSet String) : List Entry → List Entry
  | [] => []
  | e :: rest =>
    if seen.contains e.destination then choose seen rest
    else e :: choose (seen.insert e.destination) rest

def ordered (t : Tree) (nodes : List Node) :=
  let (links, deps) := nodes.partition (·.isLink)
  Resolver.orderNodes t deps ++ Resolver.orderNodes t links

def plan (root : String) (t : Tree) (nodes : List Node) :=
  choose {} ((ordered t nodes).flatMap (entries root t))

/-- The build queue predates script discovery. Use its locations but
    never overwrite a newer manifest with the queued snapshot. -/
def normalizeAt (nodes : Graph.Map Node) (queued : Node) : Graph.Map Node :=
  match nodes[queued.location]? with
  | none => nodes
  | some n =>
    if (n.pkg.get? "bin").isSome then
      nodes.insert queued.location {n with pkg := Package.Fix.fixBin n.pkg}
    else nodes

def normalize (t : Tree) (queue : List Node) : Tree :=
  {t with nodes := queue.foldl normalizeAt t.nodes, appendState := none}

def mode (current mask : Nat) : Nat :=
  let desired := 0o777 ^^^ (mask % 512)
  if (current &&& desired) == desired then current % 512 else desired % 512

def windows (data : ByteArray) : Bool :=
  let i := (data.extract 0 2048).data.findIdx (· == 10)
  data[0]? == some 35 && data[1]? == some 33 && 3 < i && i < 2048 &&
    data[i]? == some 10 && data[i-1]? == some 13

def repair (data : ByteArray) : ByteArray :=
  if windows data then
    let i := data.data.findIdx (· == 10)
    (Utf8.decode (data.extract 0 (i-1) ++ data.extract i data.size)).toUTF8
  else data

end Vnpm.Install.BinLinks
