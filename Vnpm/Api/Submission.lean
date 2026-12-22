import Vnpm.Api.Transport
import Vnpm.Api.Wire
import Vnpm.Archive.Publication
import Vnpm.Registry.Provenance

namespace Vnpm.Api.Submission

open Package Registry

structure Plan where
  release : Publish.Release
  options : Publish.Options
  base : Address.URL
  target : Address.URL

def Plan.method (p : Plan) : Submit.Method :=
  if p.options.stage then .post else .put

def path (stage : Bool) (r : Publish.Release) :=
  (if stage then "" else "/") ++ Publish.requestPath stage r

def Plan.json (p : Plan) :=
  Json.obj [("spec",.str p.release.spec.format),("path",.str (path p.options.stage p.release)),
    ("base",.str p.base.format),("url",.str p.target.format),("method",.str p.method.text),
    ("filename",.str p.release.filename),("bundle",.str (Provenance.filename p.release))]

def problem (e : Spec.Error) : Error :=
  if e.code.isEmpty && (e.message.startsWith "Cannot read properties" ||
      e.message.endsWith "is not a function") then Request.typeError e.message
  else {message := e.message,code := e.code}

def input (pkg : Json) (node : String) (npm : Json) : Json :=
  if npm == .null then pkg
  else (pkg.set "_nodeVersion" (.str node)).set "_npmVersion" npm

def argument (value : Json) : String :=
  match value with
  | .null => "null"
  | .num n => "type number (" ++ (Json.num n).render ++ ")"
  | .bool b => "type boolean (" ++ toString b ++ ")"
  | .arr _ => "an instance of Array"
  | _ => "an instance of Object"

/-- Additional algorithms never replace the two digests on the wire.
    Accept only a known algorithm and require the literal sha512 key. -/
def recognized (names : List Json) : Except Error Unit := do
  for value in names do
    let .str name := value |
      throw (Request.typeError ("The \"algorithm\" argument must be of type string. Received " ++
        argument value) "ERR_INVALID_ARG_TYPE")
    if !["md5","sha1","sha224","sha256","sha384","sha512"].contains name.toLower then
      throw {message := "Digest method not supported"}

def algorithms (names : List Json) : Except Error Unit := do
  recognized names
  if !(names.filterMap Json.string?).contains "sha512" then
    throw (Request.typeError "Cannot read properties of undefined (reading '0')")

def describe (pkg : Json) (opts : Publish.Options) : Except Error Publish.Release := do
  let name := pkg.get "name"
  let version := pkg.get "version"
  let result := Publish.prepare ⟨"/","/"⟩ pkg opts
  match result with
  | .ok r => return r
  | .error e =>
    if e.code == "EPRIVATE" || e.code == "EPACKAGEEXTENSIONS" then throw (problem e)
    if !Update.truthy name && version.string?.isSome then
      throw (Request.typeError "Cannot read properties of undefined (reading 'trim')")
    if Update.truthy name && name.string?.isNone then
      let n := Inspect.asString name
      let v := if Update.truthy version then "@" ++ Inspect.asString version else ""
      throw {
        code := "EINVALIDPACKAGENAME"
        message := "Invalid package name \"" ++ n ++ "\" of package \"" ++ n ++ v ++ "\": name must be a string."}
    if version != .null && !Update.truthy version && version.string?.isNone then
      throw (Request.typeError "version.trim is not a function")
    throw (problem e)

def route (r : Publish.Release) (opts : Publish.Options) (hints : Json) : Except Error Plan := do
  let registry ← Transport.pick (hints.set "spec" (.str r.name))
  let (base,target) ← Transport.destination registry (path opts.stage r)
  return ⟨r,{opts with registry},base,target⟩

def preview : Error := {code := "EDRYRUN",message := "Refusing to publish during a dry run"}

def plan : Json → Except Error Plan
  | .arr [.obj fields,.str node,npm,access,tag,.arr names,.bool stage,.bool dry,.obj hints] => do
    let opts : Publish.Options := {
      registry := "",nodeVersion := node,access,stage
      defaultTag := Inspect.asString tag}
    let r ← describe (input (.obj fields) node npm) opts
    algorithms names
    if dry then throw preview
    route r opts (.obj hints)
  | _ => .error invalid

def payload (data sha1 sha512 : ByteArray) : Publish.Payload :=
  ⟨data,Binary.hex sha1,"sha512-" ++ Binary.base64 sha512⟩

/-- The attachment is made from the original, compressed bytes. Only
    inspection of the archive uses the decoded entries. Never send
    data when the archive is ambiguous or carries private policy. -/
def compose (p : Plan) (data sha1 sha512 : ByteArray)
    (entries : List Vnpm.Archive.Entry) : Wire.Reply :=
  match Vnpm.Archive.Publication.body entries p.release p.options (payload data sha1 sha512) with
  | .error e => .error (problem e)
  | .ok doc => .ok ⟨p.json,doc.render.toUTF8⟩

/-- Bound the base64 part before encoding. The exact limit on the
    entire document is also applied by Wire.outgoing. -/
def fits (limit size : Nat) : Bool := 4 * ((size + 2) / 3) ≤ limit

end Vnpm.Api.Submission
