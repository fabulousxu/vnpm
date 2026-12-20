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

end Vnpm.Runtime
