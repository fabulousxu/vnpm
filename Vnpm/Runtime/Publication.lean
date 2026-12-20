import Vnpm.Archive.Publication
import Vnpm.Runtime.Diff
import Vnpm.Runtime.PackCommand

namespace Vnpm.Runtime.Publication

open CLI Config Vnpm.Archive HttpClient DiffSource

def entries (cfg : Layers) (data : ByteArray) : Run (List Entry) := do
  match ← Runtime.Archive.read data with
  | .ok values => return values.toList
  | .error reason =>
    let msg := match reason with
      | "invalid tar header" | "truncated tar entry" => "TAR_BAD_ARCHIVE: Unrecognized archive format"
      | _ => "TAR_BAD_ARCHIVE: " ++ reason
    note (warnTar cfg "tar" msg)
    throw (commandError cfg "TAR_BAD_ARCHIVE" msg)

def prepared (cfg : Layers) (tar : Tarball) (twice : Bool) : Run Json := do
  note tar.notice
  let files ← entries cfg tar.payload.data
  let pkg ← match Vnpm.Archive.Publication.prepare files with
    | .error msg => throw (commandError cfg "" msg)
    | .ok pkg => pure pkg
  let warnings := String.join ((Vnpm.Archive.Publication.warnings files pkg).map (warnTar cfg "package-json"))
  -- FileFetcher reads package.json once for chmod and once for manifest.
  -- RemoteFetcher only shares its manifest method.
  note (warnings ++ if twice then warnings else "")
  return tar.manifest pkg

def manifest (c : PackCommand.Context) (spec : Package.Spec.Result) : Run Json := do
  let cl := c.client spec
  allow cl.cfg spec false
  match spec.source with
  | .path file =>
    cl.prepareArchive
    let tar ← checked (← cl.fileTarball file none none true)
    prepared cl.cfg tar true
  | .remote url =>
    cl.prepareArchive
    prepared cl.cfg (← checked (← cl.remoteTarball spec url)) false
  | .git _ =>
    let packet ← checked (← cl.gitManifest spec)
    note packet.notice
    return packet.data
  | _ =>
    let req := (spec.registryTarget?.map Prod.fst).getD spec.request
    let packet ← checked (← cl.manifest req true)
    note packet.notice
    return packet.data

/-- Review the actual package shipped. A postpack rewrite cannot make a
    private or project-policy payload safe by changing the disk manifest. -/
def body (cfg : Layers) (release : Registry.Publish.Release) (opts : Registry.Publish.Options)
    (bytes : Registry.Publish.Payload) : Run Json := do
  let files ← entries cfg bytes.data
  match Vnpm.Archive.Publication.body files release opts bytes with
  | .error e => throw (commandError cfg e.code e.message)
  | .ok doc => return doc

/-- Each manifest observation is a separate claim. Do not let a different
    or stronger algorithm on the final read erase the first constraint. -/
def reconcile (cfg : Layers) (spec : Package.Spec.Result) (first last : Json)
    (data : ByteArray) : Run Json := do
  if spec.type == "directory" || spec.type == "git" then return last
  for observed in [first,last] do
    if let some claim := (observed.get "_integrity").string? then
      if let .error e ← verify claim data then throw (commandError cfg e.code e.message)
  if spec.type == "remote" then return last.set "_integrity" .null
  return last

end Vnpm.Runtime.Publication
