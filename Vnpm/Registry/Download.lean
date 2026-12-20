import Vnpm.Registry.Http
import Vnpm.Registry.Manifest
import Vnpm.Archive.Content

namespace Vnpm.Registry.Download

open Config Http Package

structure Target where
  url : String
  origin : String
  packageId : String
  label : String
  expected : Option String := none
  cacheTarball : Bool := true
  deriving Repr, BEq

def Target.request (t : Target) : Http.Request :=
  let headers := [("pacote-version", "22.0.1"), ("pacote-req-type", "tarball"),
    ("pacote-pkg-id", t.label)] ++ t.expected.toList.map ("pacote-integrity", ·)
  {url := t.url, headers, packageId := t.packageId}

def replaceHost (cfg : Layers) (raw : String) : Except Failure String := do
  let some url := Config.url? raw | throw ⟨"ERR_INVALID_URL", "Invalid URL"⟩
  if !safeUrl url then throw ⟨"ERR_INVALID_URL", "Invalid URL"⟩
  let pref := cfg.string "replace-registry-host" "npmjs"
  let host := if pref == "npmjs" || pref.isEmpty then "registry.npmjs.org" else pref
  if host == "never" || (host != "always" && host != authority url) then return url
  let base := cfg.string "registry"
  if !safeUrl base then throw ⟨"ERR_INVALID_URL", "Invalid URL"⟩
  let rest := ((url.splitOn "://").drop 1).headD ""
  let path := ((rest.drop (authority url).length).takeWhile (fun c => c != '?' && c != '#')).toString
  let scheme := (base.splitOn "://").headD ""
  return scheme ++ "://" ++ authority base ++ path

def remote (cfg : Layers) (spec : Spec.Result) (raw : String) : Except Failure Target := do
  let url ← replaceHost cfg raw
  let name := (spec.request.name.map (· ++ "@")).getD ""
  return {url, origin := raw, packageId := spec.format, label := "remote:" ++ name ++ url, cacheTarball := false}

def registry (cfg : Layers) (target : Spec.Request) (m : Json) : Except Failure Target := do
  let dist := m.get "dist"
  let raw := dist.text "tarball"
  if raw.isEmpty then throw ⟨"", "Invalid package manifest: no `dist.tarball` field"⟩
  let url ← replaceHost cfg raw
  let expected := Manifest.integrity dist
  if (Update.truthy (dist.get "integrity") || Update.truthy (dist.get "shasum")) && expected.isNone then
    throw ⟨Integrity.invalid.code, Integrity.invalid.message⟩
  let name := target.name.getD "undefined"
  return {
    url, origin := name ++ "@" ++ target.rawSpec, expected,
    packageId := raw, label := "registry:" ++ name ++ "@" ++ raw}

def algorithm (expected : Option String) : Integrity.Algorithm :=
  ((expected.map Integrity.parse).bind Integrity.strongest).getD .sha512

def failure (expected : Option String) (actual : Integrity.Hash) (size : Nat)
    (cause : Integrity.Error) (cacheDigest : Option Integrity.Hash := none) : Failure := Id.run do
  let some raw := expected | return ⟨cause.code, cause.message⟩
  let algorithm := actual.alg.label
  let observed := Integrity.render (cacheDigest.toList ++ [actual])
  let wanted := Integrity.render ((Integrity.parse raw).filter (·.alg == actual.alg))
  let message := s!"{raw} integrity checksum failed when using {algorithm}: wanted {wanted} but got {observed}. ({size} bytes)"
  return ⟨cause.code, message⟩

def indexIntegrity (stored measured : Integrity.Hash) :=
  if stored.alg == measured.alg then stored.render else Integrity.render [stored, measured]

end Vnpm.Registry.Download
