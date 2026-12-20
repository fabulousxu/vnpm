import Vnpm.Commands.Help
import Vnpm.CLI.Diagnostics
import Vnpm.Commands.HelpSearch

namespace Vnpm.Runtime

/-- Match the two-level, non-hidden Markdown layout of an npm installation. -/
def readDocuments (root : String) : IO (List HelpSearch.Document) := do
  let content := System.FilePath.mk root / "docs" / "content"
  unless ← content.isDir do return []
  let mut paths : Array System.FilePath := #[]
  for dir in ← content.readDir do
    if dir.fileName.startsWith "." || !(← dir.path.isDir) then continue
    for file in ← dir.path.readDir do
      if file.fileName.startsWith "." || !file.fileName.endsWith ".md" then continue
      paths := paths.push file.path
  let sorted := paths.qsort (fun a b => a.toString < b.toString)
  sorted.toList.mapM fun path => do
    let name := (((path.fileName.getD "").dropSuffix ".md").toString.dropPrefix "npm-").toString
    let text ← IO.FS.readFile path
    return ⟨name, HelpSearch.stripHeader text⟩

def readPages (root : String) : IO (List Help.Page) := do
  let man := System.FilePath.mk root / "man"
  unless ← man.isDir do return []
  let mut pages := []
  for dir in ← man.readDir do
    if !dir.fileName.startsWith "man" || !(← dir.path.isDir) then continue
    for file in ← dir.path.readDir do
      if let some page := Help.parsePage root dir.fileName file.fileName then
        pages := page :: pages
  return pages.reverse

private def viewerError (cfg : Config.Layers) (code : String) : CLI.Result :=
  CLI.commandError cfg "" ("help process exited with code: " ++ code)

/-- Pass arguments directly to the viewer. In particular, a page name never becomes
    a command string for a shell. The external program and its output are unverified. -/
def view (cfg : Config.Layers) (action : Help.Viewer) : IO CLI.Result := do
  match action with
  | .print url => return Help.printURL (cfg.flag "json") url
  | .spawn program args =>
    try
      let child ← IO.Process.spawn { cmd := program, args := args.toArray }
      let code ← child.wait
      if code == 0 then return {}
      return viewerError cfg (toString code)
    catch err =>
      match err with
      | .noFileOrDirectory .. => return viewerError cfg "ENOENT"
      | .permissionDenied .. => return viewerError cfg "EACCES"
      | _ => return CLI.commandError cfg "" err.toString
  | .browser program url =>
    try
      let out ← IO.Process.output { cmd := program, args := #[url] }
      if out.exitCode == 0 then return {}
      if out.exitCode == 127 then return Help.printURL (cfg.flag "json") url
      let result := CLI.commandError cfg (toString out.exitCode) "command failed"
      return { result with exitCode := out.exitCode }
    catch err =>
      match err with
      | .noFileOrDirectory .. => return Help.printURL (cfg.flag "json") url
      | _ => return CLI.commandError cfg "" err.toString

end Vnpm.Runtime
