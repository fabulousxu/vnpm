import Vnpm.Commands.InstalledCompletion
import Vnpm.Commands.CompletionFields
import Vnpm.Runtime.Completion

namespace Tests.Completion

open Vnpm Vnpm.Completion

-- test/lib/commands/completion.js "windows without bash". Inject the
-- platform into the actual runtime entry, before either output mode.
private def windowsShell : IO Unit := do
  let runWith := fun windows env => do
    let ctx : Config.Context := ⟨"/app", "/home", "/app/npm", "node", env, []⟩
    Runtime.complete {ctx, config := {}, paths := ⟨"/app", "/prefix"⟩} [] windows
  for env in [[], [("term", "notcygwin"), ("msystem", "nogmingw")],
      [("COMP_LINE", "npm "), ("COMP_CWORD", "1"), ("COMP_POINT", "4")]] do
    let result ← runWith true env
    unless result.exitCode == 1 && result.stdout.isEmpty && result.errorCode == "ENOTSUP" &&
        result.stderr.contains "npm completion supported only in MINGW / Git bash on Windows" do
      throw (IO.userError ("Windows completion " ++ reprStr result))
  for (windows, env) in [(false, []), (true, [("MSYSTEM", "UCRT64")]), (true, [("TERM", "cygwin")])] do
    let result ← runWith windows env
    unless result == {stdout := script} do
      throw (IO.userError ("shell completion asset " ++ reprStr env))

def run : IO Unit := do
  windowsShell
  -- test/lib/commands/completion.js, cursor in middle of word and command/flag providers.
  let env := [("COMP_CWORD", "1"), ("COMP_LINE", "npm install"), ("COMP_POINT", "7")]
  let some cursor := cursor? env ["npm", "install"] | throw <| IO.userError "missing cursor"
  unless cursor.fragment == "ins" && cursor.prior == ["npm"] &&
      (cursor? [] []).isNone && unescape "'hello'" == "hello" &&
      unescape "hello\\ world" == "hello world" do throw <| IO.userError "cursor or quoting"
  -- lib/commands/completion.js indexes the word and slices its context separately.
  let readAt := fun index point =>
    cursor? [("COMP_CWORD", index), ("COMP_LINE", "npm run test"), ("COMP_POINT", point)]
      ["npm", "run", "test"]
  for index in ["0x2", "0o2", " 2e0 ", "2.0"] do
    let some item := readAt index "-1.9" | throw <| IO.userError "missing numeric cursor"
    unless item.word == "test" && item.fragment == "tes" && item.prior == ["npm", "run"] &&
        previousWord item.prior item.index == "run" do
      throw <| IO.userError s!"numeric cursor {index}"
  for (index, expected) in [("1.2", ["npm"]), ("-1", ["npm", "run"]), ("-.8", []),
      ("NaN", []), ("-Infinity", []), ("1e6", ["npm","run","test"]),
      ("Infinity", ["npm","run","test"])] do
    let some item := readAt index "12" | throw <| IO.userError "missing non-index cursor"
    unless item.word == "" && item.fragment == "" && item.prior == expected &&
        previousWord item.prior item.index == "" do
      throw <| IO.userError s!"slice with no current or previous word {index}"
  for point in ["-.8", "NaN", "-Infinity"] do
    let some item := readAt "2" point | throw <| IO.userError "missing start cursor"
    unless item.fragment == "" do throw <| IO.userError s!"point {point} should slice to zero"
  unless previousWord ["npm","--prefix"] (some (.number 9)) == "" do
    throw <| IO.userError "index outside the word array"
  -- Completion.wrap compares code units before the terminal sees any replacement character.
  let inScript := fun (word point : String) =>
    cursor? [("COMP_CWORD", "2"), ("COMP_LINE", "npm run " ++ word), ("COMP_POINT", point)]
      ["npm", "run", word]
  let some half := inScript "a😀" "10" | throw <| IO.userError "missing split cursor"
  let possible := ["a", "a😀", "a🙂", "a🚀tail", "a🪟", "a�", "a𝕏", "a😀"]
  unless half.high? == some 0xd83d && half.suggestions possible == ["a😀", "a🙂", "a🚀tail", "a😀"] &&
      (half.output possible).stdout == "a😀\na🙂\na🚀tail\na😀\n" do
    throw <| IO.userError "UTF-16 prefix, order or duplicates"
  let some whole := inScript "a😀" "11" | throw <| IO.userError "missing whole cursor"
  let some repl := inScript "a�" "10" | throw <| IO.userError "missing replacement cursor"
  let some quoted := inScript "'a'🚀" "12" | throw <| IO.userError "missing quote cursor"
  unless whole.high?.isNone && whole.suggestions possible == ["a😀", "a😀"] &&
      repl.high?.isNone && repl.suggestions possible == ["a�"] &&
      quoted.suggestions ["a'🚀", "a🚀", "a'🪟"] == ["a'🚀"] do
    throw <| IO.userError "surrogate pair completion and quote boundaries"
  unless overlap [1,2,1,2] [9,1,2,1,2,1] == [1,2,1] && overlap [1,2] [2] == [] &&
      overlap [] [2] == [] && overlap [1,2] [] == [] do
    throw <| IO.userError "proper suffix of cursor text"
  -- Differential unit check against the independent direct scan on every
  -- pair of binary words of length zero through six.
  let binary := (List.range 7).flatMap fun width =>
    (List.range (2^width)).map fun mask =>
      (List.range width).map fun bit => if mask.testBit bit then 0xd83d else 0xde80
  unless binary.length == 127 do
    throw <| IO.userError "missing binary completion words"
  for word in binary do
    for text in binary do
      unless Kmp.longest word text == firstMatch word text do
        throw <| IO.userError s!"KMP overlap mismatch {word} {text}"
  let pat := [1,2,1,2,1,3,1]
  unless Kmp.build pat.toArray pat.tail == #[0,0,1,2,3,0,1] &&
      Kmp.longest pat (pat ++ pat) == pat &&
      Kmp.advance #[1] #[1] 1 2 == 0 do
    throw <| IO.userError "failure links or a full match followed by more units"
  let long := List.replicate 65536 97
  unless overlap long (long ++ [98]) == [] &&
      overlap (long ++ [0xd83d,0xde80]) ([98] ++ long ++ [0xd83d]) == long ++ [0xd83d] do
    throw <| IO.userError "long overlap with mismatch or a trailing high surrogate"
  -- Fish descriptions and cursor fragments use code unit limits, including
  -- the first and last code points of the supplementary planes.
  for input in ["", "abc", "�測", "πe\u0301", "a🚀b🪟", "𐀀", String.singleton (Char.ofNat 0x10ffff)] do
    let units := Utf16.units input
    for n in [:units.length+3] do
      let clipped := Utf16.takeUnits input n
      let part := units.take n
      let recovered := match Utf16.trailingHigh? part with
        | none => Utf16.units clipped
        | some h => partialUnits clipped h
      unless Utf16.length clipped == min n units.length && recovered == part do
        throw <| IO.userError s!"could not recover UTF-16 prefix {n} from {input}"
  let pad := String.ofList (List.replicate 29 'x')
  unless Utf16.takeUnits (pad ++ "💡rest") 30 == pad ++ "�" &&
      Utf16.takeUnits (pad ++ "💡rest") 31 == pad ++ "💡" do
    throw <| IO.userError "Fish description width"
  -- test/lib/commands/install.js, completion to folder - has a match.
  let some q := folder? "./ar" | throw <| IO.userError "missing relative folder query"
  let path := q.path "arborist"
  let current := { cursor with fragment := "./ar" }
  unless path == "arborist" && q.siblings current ["a","arborist","arborist.txt"] ==
      ["arborist","arborist.txt"] && uniqueFolder [path] == ["arborist"] &&
      current.suggestions [path] == [] && uniqueFolder [path, "arborist.txt"] == [] &&
      uniqueFolder [] == [] do
    throw <| IO.userError "package directory matching or final prefix check"
  unless (folder? "/") == some ⟨"/", ""⟩ && (folder? "pkgs/a") == some ⟨"pkgs", "a"⟩ &&
      (folder? "name").isNone && (folder? "https://host.invalid/a").isNone &&
      (folder? "http://host.invalid/a").isNone && isPackage ["x", "package.json"] &&
      !isPackage ["Package.json", "subpackage.json"] do
    throw <| IO.userError "folder query parsing"
  -- test/lib/commands/link.js, completion.
  unless linkNames [".bin","-test","_temp","@scope","bar","foo","ipsum","lorem"] ==
      ["@scope","bar","foo","ipsum","lorem"] do
    throw <| IO.userError "link completion directory filter"
  -- test/lib/commands/ls.js and lib/utils/installed-deep.js.
  let asciiNames := ["z", "b", "a2", "a10", "a", "A", "aa", "aA", "a", " ", "_", "@"]
  let tagged := Collate.sortBy asciiNames.zipIdx Prod.fst
  unless tagged.map Prod.snd == [9,10,11,4,8,5,3,2,6,7,1,0] &&
      (Collate.sortBy ([] : List String) id).isEmpty do
    throw <| IO.userError "ASCII English order and equal-name stability"
  let item := fun (d : Nat) (n : String) => Deep.Entry.mk d n (Collate.key n)
  let row := fun r => Json.arr [.num 0,.num 0,.num r]
  let items := [item 2 "ä",item 1 "Ω",item 1 "é",item 1 "é"]
  let ranked := Deep.ranked items (.arr [row 0,row 2,row 1,row 1])
  unless ranked == some [item 1 "é",item 1 "é",item 1 "Ω",item 2 "ä"] &&
      (Deep.ranked items (.arr [row 1,row 2])).isNone &&
      (Deep.ranked items (.arr [row 1,row 2,row 0,row 4])).isNone &&
      (Deep.ranked items (.arr [row 1,row 2,row 0,.arr [.num 1,.num 0,.num 0]])).isNone &&
      (Deep.ranked items (.arr [row 1,row 2,row 0,row (-1)])).isNone &&
      (Deep.ranked items (.arr [row 1,row 2,row 0,.str "1"])).isNone do
    throw <| IO.userError "stable depth sort or invalid locale ranks"
  let gs := ["alpha","g","alpha","dep","dep"]
  let ls := ["abc","here","abc"]
  unless Deep.combine false "" gs ls ==
      ["alpha,-g","g,-g","alpha,-g","dep,-g","dep,-g","abc","here"] &&
      Deep.combine true "a" gs ls == ["alpha","g","dep"] &&
      Deep.combine false "a" gs ls == [] && Deep.combine false "a" [] ls == ["abc","here"] do
    throw <| IO.userError "array-valued global suggestions and local deduplication"
  unless Deep.visible .null 1 && !Deep.visible .null 2 && Deep.visible (.number (-1)) 0 &&
      !Deep.visible (.number (-1)) 1 && Deep.visible (.number 1) 2 &&
      !Deep.visible (.number 1) 3 && !Deep.visible .negativeInfinity 0 && Deep.visible .infinity 999 do
    throw <| IO.userError "depth filtering"
  for name in ["ls","list","ll","la","fund","rebuild","why","explain","up","update"] do
    let input := { cursor with positional := ["npm", name], prior := ["npm", name], word := "" }
    unless plan input == .installedDeep do throw <| IO.userError s!"missing tree completion for {name}"
  let formal : CLI.OptionDoc := ⟨"field","field","","","",[],[],false,false⟩
  let alias := { formal with key := "other", aliases := ["field"], boolean := true }
  unless !isFlag [alias, formal] "--field" && isFlag [alias] "-field" &&
      isFlag [formal] "---no-no-field" && !isFlag [formal] "--no-missing" do
    throw <| IO.userError "prefer option name over alias"
  for broken in ["--a\nb", "--a\r", "--\u2028", "---\u2029"] do
    let current := { cursor with word := broken }
    let prev := { cursor with index := some (.number 2), word := "", prior := ["npm", broken] }
    unless optionSource current none == some (.error "Cannot read properties of null (reading '1')") &&
        optionSource prev none == some (.error "Cannot read properties of null (reading '2')") &&
        optionSource { current with prior := ["npm","--"] } none == none do
      throw <| IO.userError "flag pattern boundaries"
  unless !multiline "--x\t" && !multiline "--\u000b" &&
      optionSource { cursor with word := "--" } none == some (.error "customDefs is not iterable") do
    throw <| IO.userError "only JS line terminators break a flag match"
  -- test/lib/commands/{access,org,team,profile,token,audit,install-scripts}.js.
  -- Check each provider's rejection before completion.js handles it.
  for (cmd,sub) in [("access","foobar"),("org","flurb"),("team","missing-subcommand"),
      ("profile","asdf"),("token","foobar"),("audit","repare"),("install-scripts","frobnicate")] do
    let .error err := subcommands cmd [sub] | throw <| IO.userError s!"accepted {cmd} {sub}"
    let words := ["npm",cmd,sub]
    let input : Cursor := ⟨some (.number 3),"","",words,words,false,none⟩
    let code := if cmd == "audit" then some "EUSAGE" else none
    unless err.message == sub ++ " not recognized" && err.code == code && plan input == .ready [] do
      throw <| IO.userError s!"provider rejection or shell result for {cmd}"
  let scripts := ["approve","deny","ls","prune"]
  for (cmd,args,want) in [("install-scripts",[],scripts),("org",[],["set","rm","ls"]),
      ("access",[],["get","grant","list","revoke","set"]),
      ("access",["grant"],["read-only","read-write"]),("access",["grant",""],[]),
      ("access",["list"],["packages","collaborators"]),("access",["ls"],["packages","collaborators"]),
      ("access",["get"],["status"]),("access",["set"],["status=public","status=private","mfa=none",
        "mfa=publish","mfa=automation","2fa=none","2fa=publish","2fa=automation"]),
      ("token",[],["list","revoke","create"])] do
    let .ok items := subcommands cmd args | throw <| IO.userError s!"provider rejected {cmd} {args}"
    unless items == want do throw <| IO.userError s!"provider order for {cmd} {args}"
  for (cmd,subs) in [("install-scripts",scripts),("org",["add","set","rm","ls"]),
      ("access",["revoke"]),("audit",["fix","signatures"]),("token",["list","revoke","create"]),
      ("profile",["disable-2fa","disable-tfa","get","set"]),("team",["create","destroy","add","rm","ls"])] do
    for sub in subs do
      let .ok [] := subcommands cmd [sub] | throw <| IO.userError s!"unexpected {cmd} {sub} completion"
  for args in [[],[""],["","field"]] do
    let .ok values := subcommands "profile" args | throw <| IO.userError "empty profile subcommand"
    unless values == ["enable-2fa","disable-2fa","get","set"] do
      throw <| IO.userError "profile needs its first-level candidates"
  -- test/lib/commands/view.js, completion and no package completion.
  let view := { cursor with positional := ["npm","view"], word := "" }
  unless plan view == .ready [] &&
      plan { view with positional := ["npm","info","p@2","version"] } == .fields "p@2" do
    throw <| IO.userError "view completion needs a package name"
  let ctx : Config.Context := ⟨"/app","/home","/app/npm","node",[],[]⟩
  let loaded : Runtime.Loaded := {ctx,config := {},paths := ⟨"/app","/prefix"⟩}
  let prior := ["npm","--allow-git=root","--allow-remote=all","--no-offline","view","pkg"]
  let fieldCfg := Runtime.AccountCompletion.options loaded {view with prior} true
  let accountCfg := Runtime.AccountCompletion.options loaded {view with prior}
  unless fieldCfg.string "allow-git" == "root" && fieldCfg.string "allow-remote" == "all" &&
      fieldCfg.read .cli "offline" == none && accountCfg.read .cli "allow-remote" == none &&
      accountCfg.read .cli "allow-git" == none do
    throw <| IO.userError "view completion source options crossed providers"
  let manifest := Json.obj [("_id", .null), ("private", .bool true), ("omit.me", .null),
    ("authors", .arr [.obj [("name",.str "one")],.obj [("name",.str "two")],.null,
      .arr [.num 3, .obj [("age",.num 1)]]])]
  let doc := Json.obj [("name",.str "pkg"),
    ("dist-tags", .obj [("next",.str "1.0.0"),("latest",.str "2.0.0")]),
    ("versions",.obj [("2.0.0",manifest),("1.0.0",.obj [("oops",.null)])])]
  let fields := ["name","dist-tags","dist-tags.next","dist-tags.latest","versions","versions[0]",
    "versions[1]","private","authors","authors.name","authors.name","authors[2]","authors.0",
    "authors.1","authors.1.age"]
  unless Fields.fromDocument doc "latest" == some fields && (Fields.fromDocument doc "next").isNone &&
      (Fields.fromDocument doc "missing").isNone && Fields.collect (.str "x💡") == some ["0","1","2"] do
    throw <| IO.userError "view completion order, array notation and null errors"
  unless commands "conf" == ["config"] && commands "a" ==
      ["access", "approve-scripts", "audit", "author", "add"] && commands "compute" == [] do
    throw <| IO.userError "command name completion"
  let c : Cursor := ⟨some (.number 3), "--re", "--re", ["npm", "trust", "github"],
    ["npm", "trust", "github"], false, none⟩
  let .ready items := plan c | throw <| IO.userError "expected custom flags"
  unless (output c.fragment items).stdout == "--repository\n--repo\n--registry\n" &&
      items.contains "--no-allow-publish" && !items.contains "--no-repository" do
    throw <| IO.userError "boolean or alias handling"
  let .ready [] := plan { c with prior := c.prior ++ ["--"] } |
    throw <| IO.userError "flag completion past terminator"
  unless names.length == 124 && names.eraseDups == names && CLI.configKeys.length == 191 do
    throw <| IO.userError "unexpected completion catalog"
  IO.println "Shell completion cursor, command and flag tests passed."

end Tests.Completion
