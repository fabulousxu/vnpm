import Vnpm.Registry.ReleasePolicy
import Vnpm.Package.Normalize
import Vnpm.Integrity.Check

namespace Vnpm.Registry.Manifest

open Package

/-- Registry claims, kept separate from verified archive bytes. A supplied
    integrity field takes precedence over the historical SHA-1 hex field. -/
def integrity (dist : Json) : Option String := do
  let sri := dist.get "integrity"
  if Update.truthy sri then
    let hashes := Integrity.parse (← sri.string?)
    guard (!hashes.isEmpty)
    return Integrity.render hashes
  let raw ← (dist.get "shasum").string?
  guard (!raw.isEmpty)
  return "sha1-" ++ Binary.base64 (← Binary.unhex raw)

def describe (target : Spec.Request) (times picked : Json) : Json := Id.run do
  let mut m := Normalize.common picked true
  let time := times.get (m.text "version")
  if Update.truthy time then m := m.set "_time" time
  let dist := m.get "dist"
  if !Update.truthy dist then return m
  m := m.assign "_resolved" (dist.get? "tarball")
  m := m.set "_from" (.str (target.name.getD "undefined" ++ "@" ++ target.rawSpec))
  return m

def enrich (target : Spec.Request) (doc picked : Json) : Json := Id.run do
  let mut m := describe target (doc.get "time") picked
  let dist := m.get "dist"
  if let some sri := integrity dist then
    m := m.set "_integrity" (.str sri)
    for key in ["signatures", "attestations"] do
      if Update.truthy (dist.get key) then m := m.set ("_" ++ key) (dist.get key)
  return m

def select (target : Spec.Request) (doc : Json) (opts : Pick.Options) : Except Pick.Error Json :=
  (Pick.pick doc (SemVer.trim target.rawSpec) opts).map (enrich target doc)

end Vnpm.Registry.Manifest
