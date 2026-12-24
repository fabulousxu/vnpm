import Vnpm.Config.Workspaces
import Vnpm.Runtime.Workspaces

namespace Tests.Workspaces

open Vnpm Vnpm.Workspaces

def run : IO Unit := do
  -- workspaces/config/test/index.js: workspaces, no-workspaces, invalid manifest.
  let nilRule := patterns (.obj [("workspaces",.arr [.null])])
  let .error nilMsg := nilRule | throw (IO.userError "null workspace accepted")
  unless nilMsg == "Cannot read properties of null (reading 'match')" && configCode nilMsg == "" &&
      configCode "workspaces config expects an Array" == "EWORKSPACESCONFIG" &&
      (Runtime.WorkspaceError.directory "/p").startup.result.exitCode == 235 &&
      (Package.Normalize.requireContent (.bool true)).isOk == false &&
      (Package.Normalize.requireContent (.arr [])).isOk do
    throw (IO.userError "workspace startup status and normalization")
  let includes := compile ["./packages/**", "!packages/b/**", "packages/b/one"]
  unless includes.includes "packages/b/one" && includes.includes "packages/a" &&
      !includes.includes "packages/node_modules/child" && !includes.includes "packages/.hidden" &&
      !includes.includes "packages/../unsafe" do
    throw <| IO.userError "workspace inclusion"
  let readded := compile ["p/*", "!p/a", "!p/a", "p/a"]
  unless readded == ⟨["p/*"], ["p/a"]⟩ &&
      (compile ["p/*", "!p/a", "p/a"]).negative.isEmpty do
    throw (IO.userError "adjacent workspace exclusions")
  let spec := compile ["q/*", "p/**", "!p/a/**"]
  unless spec.virtual ["p", "p/a", "q/a", "p/a/y", "p/node_modules/f"] == ["q/a", "p/a"] &&
      byName [("a","q/a"),("b","p/b"),("a","p/a")] == [("a","p/a"),("b","p/b")] do
    throw (IO.userError "virtual workspace order, strict suffix and duplicate name")
  unless Pattern.test "p/+(a|b)" "p/aba" && Pattern.test "p/[[:digit:]]" "p/7" &&
      Pattern.test "p/@(.e|a)" "p/.e" && !Pattern.test "p/@(*|a)" "p/" &&
      !Pattern.test "p/*" "p/.e" && !Pattern.test "p/?" "p/🚀" do
    throw (IO.userError "workspace minimatch segments")
  let ordered := compile ["packages/b", "packages/*", "!packages/c"]
  unless ordered.order ["packages/a", "packages/b", "packages/b", "packages/c"] ==
      ["packages/b", "packages/a"] do throw <| IO.userError "pattern order or deduplication"
  let asc := ["ab","e\u0301","z","é"]
  let scan := fun (rules names : List String) =>
    (Pattern.enumerate (Pattern.start (rules.flatMap Pattern.walk)) names id).reverse
  unless scan ["*"] asc == asc.reverse && scan ["*"] asc.reverse == asc.reverse &&
      scan ["é","*"] asc == ["é","z","ab"] &&
      scan ["*","e\u0301"] asc == ["e\u0301","é","z","ab"] &&
      scan ["é","*"] ["e\u0301"] == [] &&
      scan ["Å","Å","A\u030a"] ["Å","A\u030a","Å"] == ["Å"] do
    throw (IO.userError "same-weight names changed with directory creation or literal order")
  let first := Pattern.start (Pattern.walk "**")
  let below := Pattern.visit (Pattern.start (Pattern.walk "p/**/a")) "p" false
  let consumed := Pattern.visit below "link" true
  unless (Pattern.visit first "link" true).isEmpty &&
      consumed == [⟨false,[.literal "a"]⟩] &&
      Pattern.matched (Pattern.visit consumed "a" false) &&
      (Pattern.visit below "node_modules" true).isEmpty do
    throw (IO.userError "leading and trailing workspace globstar traversal through links")
  let priority := compile ["p/a/j", "q/*", "p/*", "p"]
  unless priority.order ["p/c","p","p/a","q/b","p/a/j","p/b"] ==
      ["p","p/a","p/a/j","q/b","p/b","p/c"] &&
      (compile ["p/**","!p/a/**"]).order ["p","p/a","p/a/j","p/b"] == ["p","p/b"] &&
      (compile ["p/.*","!p/*/"]).order ["p/.e","p/b"] == [] do
    throw (IO.userError "disk prefix priorities, hidden and recursive exclusions")
  unless folderName "/proj/packages/@scope/one" == "@scope/one" &&
      folderName "/proj/packages/two" == "two" do throw <| IO.userError "fallback package name"
  let members : List Member := [⟨"foo", "/proj/a"⟩, ⟨"bar", "/proj/b"⟩]
  unless (validate members).toOption == some members &&
      (validate (members ++ [⟨"foo", "/proj/c"⟩])).toOption.isNone do
    throw <| IO.userError "duplicate workspace validation"
  unless promote "/proj/a" "/proj" members == some "/proj" &&
      promote "/proj/a/sub" "/proj" members == none do throw <| IO.userError "workspace root"
  let implicitConfig := ({} : Config.Layers).set .defaults (implicitLayer {} "/proj/a")
  let explicitConfig := implicitConfig.set .cli { bindings := [("workspace", .text "../b")] }
  unless explicitConfig.values "workspace" == [.text "../b"] &&
      explicitConfig.read .defaults "workspace" == some (.text "/proj/a") do
    throw <| IO.userError "explicit selection should not erase implicit workspace"
  -- test/lib/utils/get-workspaces.js "filter by package directory", "include workspace root".
  let request := selection explicitConfig "/proj" "/proj/a"
  unless request.matching members == [⟨"bar", "/proj/b"⟩] do throw (IO.userError "relative path")
  let ordered := { request with filters := ["bar", "foo", "bar", "missing"], includeRoot := true }
  unless (ordered.select "root" members).toOption == some (⟨"root", "/proj"⟩ :: members.reverse) do
    throw (IO.userError "ordered workspace filters")
  let packages : List Member := [⟨"a","/proj/p1/a"⟩,⟨"b","/proj/p3/b"⟩,⟨"top","/proj/child"⟩]
  let ranged : Selection := ⟨"/proj", "/proj", ["p{1..3}"], false⟩
  let missing := {ranged with filters := [""]}
  let shadow := {ranged with filters := ["!p1"], includeRoot := true}
  unless ranged.matching packages == packages.take 2 && missing.matching packages == [] &&
      shadow.apply "top" packages == [⟨"top","/proj/child"⟩,⟨"b","/proj/p3/b"⟩] &&
      ({ranged with filters := ["+(p1|p3)"]}).matching packages == packages.take 2 do
    throw (IO.userError "workspace parent patterns, empty match and same-name root override")
  let number := member "/proj/p/n" (.obj [("name",.num 1)])
  let digit := member "/proj/p/d" (.obj [("name",.str "1")])
  let array := member "/proj/p/z" (.obj [("name",.arr [])])
  let typed := {ranged with filters := ["1"]}
  unless (validate [number,digit]).isOk && typed.matching [number,digit] == [digit] &&
      number.name.label == some "1" && array.name.label == some "" &&
      (Key.root (.obj [])).label == none && (Key.root (.obj [("name",.bool false)])).label == none do
    throw (IO.userError "typed workspace identity, filter key and output label")
  let miss := { request with filters := ["missing"] }
  unless (miss.select "root" members).toOption.isNone do throw (IO.userError "missing workspace")
  IO.println "Workspace pattern, discovery, name and override tests passed."

end Tests.Workspaces
