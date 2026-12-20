import Vnpm.Package.Spec.Request
import Vnpm.SemVer.RangeParse

namespace Vnpm.Package.Spec

inductive Constraint where
  | version (v : SemVer.Version)
  | range (r : SemVer.Range)
  | tag (name : String)
  deriving DecidableEq, Repr

def Constraint.type : Constraint → String
  | .version _ => "version"
  | .range _ => "range"
  | .tag _ => "tag"

def registry (req : Request) : Except Error Constraint :=
  let spec := SemVer.trim req.rawSpec
  match SemVer.parse spec true with
  | some v => .ok (.version v)
  | none => match SemVer.Range.parse spec true with
    | some range => .ok (.range range)
    | none =>
      if !Name.urlSafe spec then
        .error ⟨"EINVALIDTAGNAME", "Invalid tag name \"" ++ spec ++ "\" of package \"" ++
          req.raw ++ "\": Tags may not have any characters that encodeURIComponent encodes."⟩
      else .ok (.tag spec)

def defaultRegistry := "https://registry.npmjs.org"

def purl (req : Request) (kind registryUrl : String) : Except Error String :=
  if kind != "version" then
    .error ⟨"EINVALIDPURLTYPE", "Invalid type \"" ++ kind ++ "\" of package \"" ++
      req.raw ++ "\": Purl can only be generated for \"version\" types."⟩
  else match req.name with
  | none => .error ⟨"", "Cannot read properties of undefined (reading 'replace')"⟩
  | some name =>
    let escaped := if name.startsWith "@" then "%40" ++ (name.drop 1).toString else name
    let repo := if registryUrl == defaultRegistry then "" else "?repository_url=" ++ registryUrl
    .ok ("pkg:npm/" ++ escaped ++ "@" ++ req.rawSpec ++ repo)

end Vnpm.Package.Spec
