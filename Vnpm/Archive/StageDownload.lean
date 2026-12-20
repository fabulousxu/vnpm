import Vnpm.Archive.Contents
import Vnpm.Data.Utf8
import Vnpm.Data.JsonError
import Vnpm.Data.Uuid
import Vnpm.Package.Update

namespace Vnpm.Archive.StageDownload

def missing := "Could not read package.json from tarball"

def candidates (entries : List Entry) :=
  entries.filter fun e => !e.directory && e.originalName == "package/package.json"

def select (entries : List Entry) : Except String Entry :=
  match candidates entries with
  | [] => .error missing
  | [e] => .ok e
  | _ => .error "Multiple package.json entries in staged tarball"

def parse (entry : Entry) : Except String Json := do
  let data := Utf8.decode entry.bytes
  let pkg ← (Json.parse data).mapError fun _ => JsonError.describe data false
  if !Package.Update.truthy pkg then throw missing
  let some name := pkg.get? "name" | throw "Cannot read properties of undefined (reading 'replace')"
  if name == .null then throw "Cannot read properties of null (reading 'replace')"
  if name.string?.isNone then throw "manifest.name.replace is not a function"
  return pkg

structure Listing where
  pkg : Json
  headers : List Tar.Header

def inspect (raw : ByteArray) : Except String Listing := do
  let entries ← (Tar.read raw).mapError (fun _ => missing)
  let pkg ← parse (← select entries.toList)
  let headers ← Contents.headers raw
  return ⟨pkg,headers⟩

def report (listing : Listing) (bytes : ByteArray) (sha1 sri : String) : Contents.Report :=
  let pkg := listing.pkg.setIfMissing "version" (.str "undefined")
  Contents.report pkg bytes.size sha1 sri listing.headers

def exportReport (listing : Listing) (r : Contents.Report) : Json :=
  let data := if (listing.pkg.get? "version").isNone then r.json.erase "version" else r.json
  .obj [(r.name,data)]

def filename (r : Contents.Report) (id : String) :=
  Contents.filename r.name (r.version ++ "-" ++ id)

def destination (r : Contents.Report) (id : String) : Except String Path :=
  let parts := [filename r id]
  if valid : Uuid.valid id && safePath parts then .ok ⟨parts,(Bool.and_eq_true_iff.mp valid).2⟩
  else .error "Refusing unsafe staged package filename"

def gzipReason (bytes : ByteArray) (diagnostic : String) : String :=
  if bytes.size ≥ 4 && bytes[2]? != some 8 then "unknown compression method"
  else if (bytes[3]?.getD 0).toNat ≥ 32 then "unknown header flags set"
  else if diagnostic.contains "unexpected end of file" then "unexpected end of file"
  else if diagnostic.contains "crc error" then "incorrect data check"
  else if diagnostic.contains "length error" then "incorrect length check"
  else "invalid compressed data"

end Vnpm.Archive.StageDownload
