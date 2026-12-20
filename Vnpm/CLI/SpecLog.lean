import Vnpm.Data.Inspect
import Vnpm.Package.Spec
import Vnpm.Config.Redact

namespace Vnpm.CLI.SpecLog

open Package

private def block (name : String) (rows : List (String × String)) : String :=
  let body := String.intercalate ",\n" (rows.map fun p => p.1 ++ ": " ++ p.2)
  name ++ " {\n  " ++ body.replace "\n" "\n  " ++ "\n}"

private def hosted (color : Bool) (r : Hosted.Repo) : String := Id.run do
  let str := fun v => Inspect.value (some (.str v)) color
  let null := Inspect.value (some .null) color
  let fn := fun (key : String) (name : String) =>
    (key,(Inspect.piece ("[Function: " ++ name ++ "]") "36" color).text)
  let names := ["ssh","sshurl","edit","browse","browsetree","browseblob","docs",
    "https","file","shortcut","path","bugs"]
  let mut rows := names.map fun n => fn (n ++ "template") (n ++ "template")
  let gist := r.provider == "gist"
  let github := r.provider == "github"
  let sr := r.provider == "sourcehut"
  let bb := r.provider == "bitbucket"
  let protocols := (if github then ["git:","http:"] else if gist then ["git:"] else []) ++
    (if sr then ["git+ssh:","https:"] else ["git+ssh:","git+https:","ssh:","https:"])
  let tree := if bb then "src" else "tree"
  let edit := if bb then "?mode=edit" else if r.provider == "gitlab" then "-/edit" else "edit"
  rows := rows ++ [fn "hashformat" (if gist then "hashformat" else "formatHashFragment"),
    ("protocols",Inspect.value (some (.arr (protocols.map Json.str))) color), ("domain",str r.host)]
  if !gist then rows := rows ++ [("treepath",str tree),("blobpath",str (if github then "blob" else tree))]
  if !sr then rows := rows ++ [("editpath",str edit)]
  if github || gist then rows := rows ++ [fn "gittemplate" "gittemplate"]
  let parts := r.project.splitOn "/"
  let options := Json.obj [("noGitPlus",.bool true),("noCommittish",.bool true)]
  return block "GitHost" (rows ++ [fn "tarballtemplate" "tarballtemplate",fn "extract" "extract",
    ("type",str r.provider),("user",if parts.length ≤ 1 then null else str (String.intercalate "/" parts.dropLast)),
    ("auth",if r.auth.isEmpty then null else str "***"),("project",str (parts.getLast?.getD "")),
    ("committish",if r.ref.isEmpty then null else str (r.ref.dropPrefix "#").toString),
    ("default",str r.scheme),("opts",Inspect.value (some options) color)])

private def fields (cwd : String) (color : Bool) (p : Spec.Result) : List (String × String) :=
  let str := fun v => Inspect.value (some (.str (Config.redact v))) color
  let undef := Inspect.value none color
  let null := Inspect.value (some .null) color
  let opt := fun (s : Option String) => (s.map str).getD undef
  let g := match p.source with | .git repo => some repo | _ => none
  let attrs := g.map (·.attrs) |>.getD {}
  [("type",str p.type),("registry",if p.registry then Inspect.value (some (.bool true)) color else undef),
   ("where",if ["file","directory"].contains p.type then str cwd else undef),
   ("raw",str p.request.raw),("name",opt p.request.name),("escapedName",opt p.request.escapedName?),
   ("scope",opt p.request.scope?),("rawSpec",str p.request.rawSpec),
   ("saveSpec",(p.save?.map str).getD null),("fetchSpec",(p.fetch?.map str).getD null),
   ("gitRange",opt attrs.range),("gitCommittish",if attrs.noFragment then null else opt attrs.commit),
   ("gitSubdir",opt attrs.subdir),("hosted",((g.bind (·.hosted)).map (hosted color)).getD undef)]

def render (cwd : String) (color : Bool) (p : Spec.Result) : String :=
  let nested := match p.source with
    | .alias target c => [("subSpec",block "Result" (fields cwd color ⟨target,.registry c⟩))]
    | _ => []
  block "Result" (fields cwd color p ++ nested)

end Vnpm.CLI.SpecLog
