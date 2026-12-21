import Vnpm.Integrity.Check
import Vnpm.Data.Object
import Std.Data.HashMap

namespace Vnpm.Cache

open Integrity

def tag : String :=
  "Signature: 8a477f597d28d172789f06886806bc55\n" ++
  "# This file is a cache directory tag created by cacache.\n" ++
  "# For information about cache directory tags, see https://bford.info/cachedir/\n"

def segments (digest : ByteArray) : List String :=
  let s := Binary.hex digest
  [(s.take 2).toString, ((s.drop 2).take 2).toString, (s.drop 4).toString]

def bucket (keyDigest : ByteArray) := "index-v5" :: segments keyDigest

def content (h : Hash) : Option (List String) := do
  let bytes ← Binary.decode64 h.digest
  guard (bytes.size == h.alg.bytes)
  return "content-v2" :: h.alg.label :: segments bytes

structure Entry where
  key : String
  integrity : String
  time : Int
  size : Option Nat := none
  metadata : Option Json := none
  deriving Repr, BEq

def Entry.encode (e : Entry) : Json :=
  let integrity := if e.integrity.isEmpty then Json.null else Json.str e.integrity
  let data := Json.obj [("key", .str e.key), ("integrity", integrity), ("time", .num ⟨e.time, 0⟩)]
  let size := e.size.map (fun n => Json.num ⟨n, 0⟩)
  (data.assign "size" size).assign "metadata" e.metadata

def Entry.decode (raw : String) : Option Entry := do
  let d ← (Json.parse raw).toOption
  let key ← (d.get "key").string?
  let time := (d.get "time").render.toInt?.getD 0
  return {key, integrity := d.text "integrity", time, size := (d.get "size").render.toNat?,
          metadata := d.get? "metadata"}

def Entry.active (e : Entry) := !e.integrity.isEmpty

def validRow (claimed measured payload : String) : Option Entry :=
  if claimed == measured then Entry.decode payload else none

def find (key : String) (entries : List Entry) : Option Entry :=
  (entries.reverse.find? (·.key == key)).filter Entry.active

abbrev Index := Std.HashMap String Entry

def update (state : Index) (e : Entry) : Index :=
  if e.active then state.insert e.key e else state.erase e.key

/-- Replay one validated bucket in file order, preserving all earlier buckets. -/
def index (entries : List Entry) (prior : Index := {}) : Index := entries.foldl update prior

def requestKey (url : String) := "make-fetch-happen:request-cache:" ++ url

end Vnpm.Cache
