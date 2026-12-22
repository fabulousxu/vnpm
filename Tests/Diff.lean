import Lean.Data.Json
import Vnpm.Diff.Plan
import Vnpm.Diff.Format
import Vnpm.Data.Json

namespace Tests.Diff

open Vnpm Vnpm.Diff

private def entry (j : Json) : Option File :=
  if j == .null then none else some ⟨j.text "content", j.text "mode", none⟩

def patchProbe (input : String) : Lean.Json := Id.run do
  let .ok data := Json.parse input | return .null
  let o := data.get "opts"
  let flag := fun key => o.get key == .bool true
  let opts : Options := {
    context := (o.get "diffUnified").render.toInt?.getD 3
    ignoreSpace := flag "diffIgnoreAllSpace", color := flag "color"
    nameOnly := flag "diffNameOnly", noPrefix := flag "diffNoPrefix"
    srcPrefix := o.text "diffSrcPrefix", dstPrefix := o.text "diffDstPrefix"
    tagPrefix := o.text "tagVersionPrefix"}
  let files := (data.get "files").items.map fun f =>
    (⟨f.text "name", entry (f.get "a"), entry (f.get "b")⟩ : Pair)
  let .ok out := Diff.format opts "1.0.0" "2.0.0" files | return .null
  return .str out

def run : IO Unit := do
  -- lib/commands/diff.js: default project comparison and local install lookup.
  let pkg := Json.obj [("name", .str "root"), ("dependencies", .obj [("p", .str "^1")])]
  let project : Project := ⟨⟨"/project", "/home"⟩, "/project", "next", some pkg, none⟩
  unless (plan project []).toOption == some (.direct "root@next" "file:/project") &&
      (plan project ["1", "2"]).toOption == some (.direct "root@1" "root@2") &&
      (plan project ["./old"]).toOption == some (.direct "file:/project/old" "file:/project") &&
      !(plan project ["./local.tgz"]).isOk && !(plan project ["a","b","c"]).isOk &&
      !(plan {project with pkg := none} []).isOk do
    throw (IO.userError "invalid project diff plan")
  let root := Graph.Node.create project.dir "" pkg
  let p := Graph.Node.create project.dir "node_modules/p" (.obj [("name", .str "p"), ("version", .str "1.0.0")])
  let .ok tree := Graph.Tree.build {root := project.dir, home := "/home"} [root, p] |
    throw (IO.userError "diff tree")
  let project := {project with tree := some tree}
  let .ok (.wanted current req range) := plan project ["p"] |
    throw (IO.userError "expected wanted-version lookup")
  unless current == "p@file:/project/node_modules/p" && req.name == some "p" && range == "^1" &&
      (plan project ["p@2"]).toOption == some (.direct current "p@2") &&
      (plan project ["p", "q"]).toOption == some (.direct current "q@*") do
    throw (IO.userError "installed package was not selected")
  -- libnpmdiff/test/format-diff.js: added file, removed file, changed file mode,
  -- binary file, nothing to diff, diffUnified=0.
  for s in ["", "\n", "\n\n", "a\r\nb\n", "a\nb", "中文\r"] do
    unless String.join (lines s) == s do throw (IO.userError "line ending loss")
  let a := lines "first\nold\nlast\n"
  let b := lines "first\nnew\nlast\n"
  let .ok edits := script a b | throw (IO.userError "diff search failed")
  unless edits == [.keep "first\n" "first\n", .drop "old\n", .add "new\n", .keep "last\n" "last\n"] &&
      hunks {context := 0} edits.toArray == "@@ -2,1 +2,1 @@\n-old\n+new\n" &&
      checks a b false edits && !(checks a b false edits.tail) && !(script a b false 1).isOk do
    throw (IO.userError "edit replay or budget")
  let f : File := ⟨"a", "100644", none⟩
  let changed := {f with mode := "100755"}
  let .ok patch := Diff.format {} "1" "2"
      [⟨"old", some f, none⟩, ⟨"bin.png", none, some f⟩, ⟨"script", some f, some changed⟩] |
    throw (IO.userError "multi-file patch failed")
  unless patch.contains "-a\n\\ No newline at end of file" &&
      patch.contains "+++ b/bin.png\ndiff --git a/script b/script\nold mode 100644\nnew mode 100755" &&
      !(patch.contains "+a\n") && !textFile ".png" && textFile "img.PNG" do
    throw (IO.userError "file mode or binary diff")
  let .ok empty := Diff.format {} "1" "2" [⟨"same", some f, some f⟩] |
    throw (IO.userError "identity patch failed")
  unless empty == "" do throw (IO.userError "identity patch is nonempty")
  IO.println "Edit replay, context windows, modes and binary diff checks passed."

end Tests.Diff
