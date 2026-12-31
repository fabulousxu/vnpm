import Vnpm.Integrity.Check
import Vnpm.Data.Object

namespace Vnpm.Archive

open Integrity

/-- Self-measured content is never considered a match against an external claim. -/
inductive Payload where
  | measured (data : ByteArray) (hash : Hash)
  | checked (value : Verified)

def Payload.data : Payload → ByteArray
  | .measured bytes _ => bytes
  | .checked v => v.data

def Payload.hash : Payload → Hash
  | .measured _ h => h
  | .checked v => v.measured

def capture (expected : Option String) (bytes : ByteArray) (hash : Hash) : Except Error Payload :=
  match expected with
  | none => .ok (.measured bytes hash)
  | some raw => (accept (parse raw) bytes hash none).map Payload.checked

structure Tarball where
  payload : Payload
  resolved : String
  origin : String
  notice : String := ""

def Tarball.manifest (t : Tarball) (pkg : Json) : Json :=
  ((pkg.set "_integrity" (.str t.payload.hash.render)).set "_resolved" (.str t.resolved)).set "_from" (.str t.origin)

/-- pacote learns the public integrity field from its cache event. A
    no-store download still has a local measurement, but the document
    must retain a null field when that event did not occur. -/
def Tarball.document (t : Tarball) (tag : String) (pkg : Json) (reported := true) : Json :=
  let version := pkg.text "version" "undefined"
  let tags := Json.obj ((pkg.get? "version").toList.map (tag, ·))
  let integrity := if reported then Json.str t.payload.hash.render else .null
  let dist := Json.obj [("tarball", .str ("file:" ++ t.resolved)), ("integrity", integrity)]
  let release := if reported then t.manifest pkg else (t.manifest pkg).set "_integrity" .null
  .obj [("name", pkg.get "name"), ("dist-tags", tags),
    ("versions", .obj [(version, release.set "dist" dist)])]

end Vnpm.Archive
