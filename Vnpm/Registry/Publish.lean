import Vnpm.Registry.Submit
import Vnpm.Package.Fix
import Vnpm.Package.Spec
import Vnpm.Data.Object
import Vnpm.SemVer.Order

namespace Vnpm.Registry.Publish

open Package

abbrev Error := Spec.Error

def extensions : Error := ⟨"EPACKAGEEXTENSIONS",
  "packageExtensions is only honored at the project root and must not be published."⟩

def privatePackage (workspace := false) : Error :=
  ⟨"EPRIVATE","This package has been marked as private\n" ++ (if workspace then "  " else "") ++
    "Remove the 'private' field from the package.json to publish it."⟩

def checkProject (pkg : Json) : Except Error Unit :=
  if !Update.truthy (pkg.get "private") && (pkg.get? "packageExtensions").isSome then
    .error extensions
  else .ok ()

def publishable (pkg : Json) : Except Error Unit :=
  if Update.truthy (pkg.get "private") then .error (privatePackage false)
  else checkProject pkg

structure Options where
  registry : String
  nodeVersion : String
  npmVersion : Option String := none
  defaultTag : String := "latest"
  access : Json := .null
  stage : Bool := false

/-- The runtime supplies both measured digests from the same bytes as
    those handed to getContents, with no second read of the source. -/
structure Payload where
  data : ByteArray
  shasum : String
  integrity : String

def resolve (ctx : Spec.Context) (pkg : Json) : Except Error Spec.Result := do
  if (pkg.get? "version").isNone then
    throw ⟨"","Cannot read properties of undefined (reading 'trim')"⟩
  if pkg.get "version" == .null then
    throw ⟨"","Cannot read properties of null (reading 'trim')"⟩
  if (pkg.get "version").string?.isNone then throw ⟨"","spec.toLowerCase is not a function"⟩
  Spec.resolve ctx (pkg.text "name") (pkg.text "version")

structure Release where
  name : String
  version : String
  tag : String
  spec : Spec.Result
  manifest : Json

def patch (pkg : Json) (opts : Options) (name version : String) : Json := Id.run do
  let mut metadata := pkg.set "_nodeVersion" (.str opts.nodeVersion)
  if let some v := opts.npmVersion then metadata := metadata.set "_npmVersion" (.str v)
  metadata := metadata.set "name" (.str name)
  metadata := metadata.set "version" (.str version)
  return metadata.erase "patchedDependencies"

def prepare (ctx : Spec.Context) (pkg : Json) (opts : Options) : Except Error Release := do
  publishable pkg
  let spec ← resolve ctx pkg
  let name ← (Fix.fixName (pkg.get "name")).mapError (fun e => (⟨"",e⟩ : Error))
  if name.isEmpty || spec.request.name.isNone then throw ⟨"EINVALIDPACKAGENAME","Missing package name"⟩
  let some version := SemVer.clean (pkg.text "version") |
    throw ⟨"EBADSEMVER","invalid semver: " ++ pkg.text "version"⟩
  if spec.request.scope?.isNone && opts.access.string? == some "restricted" then
    throw ⟨"EUNSCOPED","Can't restrict access to unscoped packages."⟩
  let tag := if Update.truthy (pkg.get "tag") then Inspect.asString (pkg.get "tag") else opts.defaultTag
  return ⟨name,version,tag,spec,patch pkg opts name version⟩

def Release.filename (r : Release) := r.name ++ "-" ++ r.version ++ ".tgz"
def Release.id (r : Release) := r.name ++ "@" ++ r.version

def tarballURL (registry : String) (r : Release) : Except Error String := do
  let some base := Address.parse registry | throw ⟨"ERR_INVALID_URL","Invalid URL"⟩
  let some url := Address.resolve base (r.name ++ "/-/" ++ r.filename) |
    throw ⟨"ERR_INVALID_URL","Invalid URL"⟩
  -- This spelling is npm's wire convention for installable mirrors.
  return {url with scheme := "http"}.format

def dist (old : Json) (bytes : Payload) (url : String) : Json :=
  let attrs := Json.obj (Update.entries old)
  let attrs := attrs.set "integrity" (.str bytes.integrity)
  let attrs := attrs.set "shasum" (.str bytes.shasum)
  attrs.set "tarball" (.str url)

def manifest (r : Release) (bytes : Payload) (url : String) : Json :=
  (r.manifest.set "_id" (.str r.id)).set "dist" (dist (r.manifest.get "dist") bytes url)

def attachment (data : ByteArray) : Json :=
  .obj [("content_type",.str "application/octet-stream"),("data",.str (Binary.base64 data)),
        ("length",.num data.size)]

def metadata (r : Release) (access : Json) (bytes : Payload) (url : String) : Json :=
  let tags := if r.tag == "__proto__" then Json.obj [] else .obj [(r.tag,.str r.version)]
  let first := (Json.obj [("_id",.str r.name),("name",.str r.name)]).assign "description"
    (r.manifest.get? "description")
  .obj (first.fields ++ [("dist-tags",tags),("versions",.obj [(r.version,manifest r bytes url)]),
    ("access",access),("_attachments",.obj [(r.filename,attachment bytes.data)])])

def body (r : Release) (opts : Options) (bytes : Payload) : Except Error Json := do
  return metadata r opts.access bytes (← tarballURL opts.registry r)

structure Request where
  path : String
  change : Submit.Change

def requestPath (stage : Bool) (r : Release) : String :=
  (if stage then "/-/stage/package/" else "") ++ r.spec.request.escapedName?.getD "undefined"

def request (stage dry : Bool) (r : Release) (doc : Json) : Option Request :=
  if dry then none else
    some ⟨requestPath stage r,Submit.json (if stage then .post else .put) doc⟩

end Vnpm.Registry.Publish
