import Vnpm.Api.PackInput
import Vnpm.Api.PackGitNetwork
import Vnpm.Archive.GitBins
import Vnpm.Package.Format

namespace Vnpm.Api.ArbIdealFetch

open Package Registry.SourcePolicy Vnpm.Archive

/-- A directory reached through a dependency edge is subject to the same
    root policy as the other sources. There is no pack command exemption. -/
def route (ctx : Spec.Context) (s : Spec.Result) (policy : Json) (root : Bool) : Result := do
  Pack.permission s policy root false
  if !PackInput.replay ctx s then throw invalid
  return PackInput.describe s true false

def prepare (i : PackInput.Input) (policy : Json) (root : Bool) : Result := do
  route (PackInput.context i) (← PackInput.parse i) policy root

def claim (raw : String) : Json :=
  match Integrity.parse raw with
  | [] => .null
  | xs => .str (Integrity.render xs)

def plan : Json → Result
  | .arr [.str cwd,.str home,.str base,.null,.str raw,.obj policy,.bool root] =>
    prepare ⟨cwd,home,base,none,raw⟩ (.obj policy) root
  | .arr [.str cwd,.str home,.str base,.str name,.str raw,.obj policy,.bool root] =>
    prepare ⟨cwd,home,base,some name,raw⟩ (.obj policy) root
  | .str raw => .ok (claim raw)
  | _ => .error invalid

/-- Keep the original layout alongside the package. Only a confirmed Git
    revision can supply the separate resolution slot. -/
def packet (pkg : Json) (raw : String) (resolution : Json := .null) : Wire.Packet :=
  let style := rawLayout raw
  {metadata := .arr [pkg,.str style.newline,.str style.indent,resolution]}

def git (resolved : Except Error String) (pkg : Json) (raw : String) : Wire.Reply := do
  let addr ← resolved
  return packet pkg raw (.str addr)

def isManifest (file : Entry) : Bool := !file.directory && file.path.parts == ["package.json"]

def readPackage (entries : Array Entry) : Except String (Json × String) := do
  let some file := entries.findRev? isManifest | throw "package.json missing from archive"
  let some raw := String.fromUTF8? file.bytes | throw "invalid package.json encoding"
  let pkg ← Json.parseFile raw
  let bins ← GitBins.discover pkg (entries.map (·.path.text))
  return (Normalize.withBins pkg bins,raw)

def unpack (entries : Array Entry) : Except String Wire.Packet := do
  let (pkg,raw) ← readPackage entries
  return packet pkg raw

def archive (entries : Except String (Array Entry)) : Wire.Reply :=
  (entries.bind unpack).mapError fun message => {code := "TAR_BAD_ARCHIVE",message}

end Vnpm.Api.ArbIdealFetch
