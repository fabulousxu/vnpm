import Vnpm.Archive.GitModules

namespace Tests.GitModules

open Vnpm Vnpm.Archive.GitModules Vnpm.Package.GitModule

private def config (name field value : String) := s!"submodule.{name}.{field}\n{value}\x00"

def run : IO Unit := do
  let id := String.ofList (List.replicate 40 'a')
  let row := s!"160000 commit {id}       -\tdep/source"
  let .ok ⟨#[], #[item]⟩ := layout (row ++ "\x00") | throw (IO.userError "missing gitlink")
  let path := config "lib.one" "path" "dep/source"
  let url := config "lib.one" "url" "../lib"
  let cfg := path ++ url ++ config "lib.one" "branch" "main"
  let .ok urls := mapping cfg | throw (IO.userError "missing submodule map")
  let some u := Package.GitRemote.parse "https://host:1234/o/repo" |
    throw (IO.userError "missing remote origin")
  let some child := plan (.remote u) "mount" urls item | throw (IO.userError "invalid child plan")
  unless child.commit.text == id && child.mount == "mount/dep/source" &&
      child.origin == .remote {u with path := "o/lib"} &&
      (plan (.remote u) "" {} item).isNone &&
      (link (row ++ "/../outside")).isNone && (link (row ++ "/.git/config")).isNone &&
      (link (row.replace "commit" "blob")).isNone &&
      !(layout row).isOk && !(layout ("160000 blob " ++ id ++ " -\tsub\x00")).isOk do
    throw (IO.userError "gitlink scope or object type")
  for (base,expected) in [("ssh://git@host:1234/o/source","ssh://git@host:1234/o/lib"),
      ("git@host:o/source","git@host:o/lib")] do
    let some parent := Package.GitRemote.parseWith true base | throw (IO.userError base)
    let some target := Package.GitRemote.parseWith true expected | throw (IO.userError expected)
    unless resolve (.remote parent) "../lib" == some (.remote target) &&
        resolve (.remote parent) expected == some (.remote target) do throw (IO.userError expected)
    for raw in ["ssh://another@host:1234/o/lib", "ssh://git@host:1235/o/lib", "git@other:o/lib",
        "ssh://git@other:1234/o/lib", "file:///tmp/lib", "https://host/o/lib", "other@host:o/lib"] do
      if (resolve (.remote parent) raw).isSome then throw (IO.userError ("unexpected SSH module " ++ raw))
  let disk := Origin.disk "/tmp/group" "/tmp/group/repo"
  unless resolve disk "../lib" == some (.disk "/tmp/group" "/tmp/group/lib") &&
      resolve disk "file:///tmp/group/lib" == some (.disk "/tmp/group" "/tmp/group/lib") &&
      (resolve (.disk "/" "/source") "../lib").isNone do throw (IO.userError "disk submodule")
  for raw in ["../.git", "/tmp/group-extra/lib", "file:///tmp/group/../lib", "file://server/group/lib",
      "../../outside", "lib", "../x\ny", "https://host/a", "//host/a", "ssh:bad"] do
    if (resolve disk raw).isSome then throw (IO.userError ("unexpected disk module " ++ raw))
  for raw in ["file:///tmp/group/lib", "/tmp/group/lib", "https://host:1235/o/lib",
      "http://host:1234/o/lib", "https://other:1234/o/lib", "../a?x=1", "../a%00",
      "https://who@host:1234/o/lib", "ssh://host:1234/o/lib", "ext::other"] do
    if (resolve (.remote u) raw).isSome then throw (IO.userError ("unexpected remote module " ++ raw))
  for raw in ["", path, url, path ++ url ++ url, cfg ++ path, cfg ++ "truncated",
      cfg ++ config "lib.one" "update" "!cmd", cfg ++ "include.path\n/tmp/file\x00",
      cfg ++ config "two" "url" "../lib" ++ config "two" "path" "dep/source",
      config "x" "path" "../lib" ++ config "x" "url" "../lib"] do
    if (mapping raw).isOk then throw (IO.userError "unexpected mapping")
  let left : Balance := ⟨128, 2⟩
  unless left.reserve 128 2 == some ⟨0,0⟩ && (left.reserve 129 1).isNone &&
      (left.reserve 12 3).isNone do throw (IO.userError "submodule limits")
  IO.println "Submodule scope, Git URLs, nested mounts, .gitmodules records and cumulative limits passed."

end Tests.GitModules
