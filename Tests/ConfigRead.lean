import Vnpm.Commands.Config
import Vnpm.Config.Export

namespace Tests.ConfigRead

open Vnpm Vnpm.Config

/-- nopt/lib/type-defs.js validateUrl and npm config get/set. -/
private def checkUrls : IO Unit := do
  for (s,want) in [
      ("HTTPS://EXAMPLE.INVALID:00443/a/../p", "https://example.invalid/p"),
      ("http://EXAMPLE.INVALID:008080/a/./b//c/..", "http://example.invalid:8080/a/b//"),
      ("http://192.0.513", "http://192.0.2.1/"),
      ("http://[2001:0DB8:0:0:1:0:0:2]:80/", "http://[2001:db8::1:0:0:2]/"),
      ("http://[::ffff:192.0.2.1]/", "http://[::ffff:c000:201]/"),
      ("https://test.invalid?q=a b#", "https://test.invalid/?q=a%20b#"),
      ("https://test.invalid/a\\b?q=x\\y#f\\g", "https://test.invalid/a/b?q=x\\y#f\\g"),
      ("https://test.invalid/a/.%2E/b", "https://test.invalid/b"),
      ("https://bücher.invalid/包", "https://xn--bcher-kva.invalid/%E5%8C%85"),
      ("https://%C3%BC.invalid", "https://xn--tda.invalid/"),
      ("https://例子.测试", "https://xn--fsqu00a.xn--0zwm56d/"),
      ("https://ＦＯＯ。ｉｎｖａｌｉｄ", "https://foo.invalid/"),
      ("ftp:EXAMPLE.INVALID:21", "ftp://example.invalid/"),
      ("wss://EXAMPLE.INVALID:0443", "wss://example.invalid/"),
      ("file://localhost/c|/folder/../../top", "file:///c:/top"),
      ("file:C:\\projects\\app", "file:///C:/projects/app"),
      ("git+https://HOST.INVALID/a b", "git+https://HOST.INVALID/a%20b"),
      ("custom:/..//q", "custom:/.//q"),
      ("opaque:a b  ?a='b c'", "opaque:a b %20?a='b%20c'")] do
    unless Url.option s == some want do throw (IO.userError ("URL mismatch " ++ s))
    for key in urlKeys do
      unless checkedUrl? key (.text s) == some (.text want) do
        throw (IO.userError ("URL option " ++ key ++ " = " ++ s))
  for s in ["a/b","//host.invalid","https://", "http://test.invalid:65536",
      "http://test.invalid:-1", "http://192.0.2.256", "http://192.0.2.08",
      "http://[:::]", "http://[1:2:3:4:5:6:7::8]", "http://[::ffff:192.0.02.1]",
      "https://bad%20host.invalid", "https://%XX.invalid", "file://test.invalid:"] do
    unless (Url.option s).isNone do throw (IO.userError ("accepted invalid URL " ++ s))
  unless Idna.ascii "é.invalid" == Idna.ascii "e\u0301.invalid" &&
      Idna.ascii "한글.invalid" == Idna.ascii "한글.invalid" &&
      Idna.ascii "억.invalid" == some "xn--rud7923g.invalid" &&
      Idna.ascii "억.a\u0301" == some "xn--ph5b.xn--1ca" &&
      (Idna.ascii "\u0301e.invalid").isNone do throw (IO.userError "Unicode domain mapping")
  for n in [0,1,255,256,65535,65536,16777215,16777216,4294967295] do
    let parts := Url.IPv4.octets n
    unless Url.IPv4.pack parts == some n do throw (IO.userError "IPv4 packing")
  for i in [:256] do
    let words := (List.range 8).map fun j => if i / 2^j % 2 == 1 then j+1 else 0
    unless Url.IPv6.parse (Url.IPv6.render words) == some words do
      throw (IO.userError ("IPv6 compression " ++ toString i))

/-- Inspect the same packed cells and interval search used at runtime. -/
private def checkDomainTable : IO Unit := do
  let mut previous := 0
  for i in [:Idna.Data.bandData.size/16] do
    let start := Idna.Data.cell Idna.Data.bandData (4*i)
    unless (if i == 0 then start == 0 else previous < start) &&
        Idna.Data.band start == 4*i &&
        (i == 0 || Idna.Data.band (start-1) == 4*(i-1)) do
      throw (IO.userError s!"invalid character band {i}")
    previous := start
  for i in [:Idna.Data.pairData.size/12] do
    let first := Idna.Data.cell Idna.Data.pairData (3*i)
    let second := Idna.Data.cell Idna.Data.pairData (3*i+1)
    let result := Idna.Data.cell Idna.Data.pairData (3*i+2)
    unless Idna.combine first second == some result do
      throw (IO.userError s!"invalid composition pair {i}")

/-- ini/lib/ini.js dotted sections, nopt.clean and @npmcli/config loadFile. -/
private def checkIndexed (ctx : Context) : IO Unit := do
  let read := fun input => (parseDocument ctx (Ini.decode input)).lookup "tag"
  let fields : Json.Fields := [("k",.bool true)]
  let nested : Value := .indexed [.section fields]
  let plain : Value := .array [.obj fields]
  unless read "tag[]=x\n[tag.0]\nk=true\n" == some nested &&
      read "tag[]='{\"k\":true}'\n" == some plain &&
      nested.json == plain.json && nested.noPrimitive && !plain.noPrimitive do
    throw (IO.userError "array section and quoted JSON object identity")
  unless read "tag[]=x\n[tag.0.deep]\nk=true\n" ==
      some (.indexed [.section [("deep",.obj fields)]]) &&
      read "tag[]='{\"k\":true}'\n[tag.0.deep]\nk=true\n" ==
      some (.array [.obj (fields ++ [("deep",.obj fields)])]) do
    throw (IO.userError "nested sections retain an existing object")
  let expanded := {ctx with env := [("KEY","tag")]}
  unless parseDocument expanded (Ini.decode "tag[]=y\n${KEY}[]=x\n[${KEY}.0]\nk=true\n") ==
      [("tag",nested)] do
    throw (IO.userError "section marker follows last interpolated spelling")
  let gap := Ini.decode "tag[]=left\n[tag]\n3=right\n"
  let sparse : Value := .indexed [.value (some (.str "left")),.hole,.hole,.value (some (.str "right"))]
  let dense : Value := .array [.str "left",.null,.null,.str "right"]
  unless parseDocument ctx gap == [("tag",sparse)] &&
      sparse.json == dense.json && sparse.render == dense.render &&
      Ini.encode gap == "tag[]=left\ntag[]=undefined\ntag[]=undefined\ntag[]=right\n" &&
      Validation.validationEntries [("tag",sparse)] == [("tag",.text "right"),("tag",.text "left")] &&
      Validation.validationEntries [("tag",dense)] ==
        [("tag",.text "right"),("tag",.null),("tag",.null),("tag",.text "left")] do
    throw (IO.userError "missing array positions, explicit nulls and INI output")
  let inherited := Dependencies.setList {} "omit" (nested.values ++ [.text "dev"])
  unless inherited.bindings == [("omit",.indexed [.section fields,.value (some (.str "dev"))])] do
    throw (IO.userError "dependency list lost a section")
  let dates ← Runtime.fileDates (parseDocument ctx (Ini.decode
    "before[]=2024-01-01\n[before.3]\nk=true\n"))
  let (prefixLayer,stopped) := Validation.prepareFile (Validation.dateView dates)
  unless stopped && prefixLayer.bindings == [("before",.text "2024-01-01T00:00:00.000Z")] &&
      (Validation.dateView {dates with bindings := [("before",dense)]}).bindings == [("before",dense)] do
    throw (IO.userError "dated section must stop after the last present prefix item")

/-- nopt.clean applies each validator to one top-level item at a time. -/
private def checkNested (ctx : Context) : IO Unit := do
  let source := "tag[]='[0,1]'\n[tag.0.1]\nk=true\n[tag.0.0.child]\ny=ok\n"
  let row := ArrayItem.nested [.section [("child",.obj [("y",.str "ok")])],.section [("k",.bool true)]]
  let raw := Ini.decode source
  let some value := (parseDocument ctx raw).lookup "tag" | throw (IO.userError "nested tag missing")
  unless value == .indexed [row] && value.noPrimitive && value.json == (.obj raw.entries : Json).get "tag" &&
      value.present == [Value.ofItem row] && (Value.ofItem row).noPrimitive &&
      Value.fromValues value.values == value do
    throw (IO.userError "nested sections and raw JSON projection")
  let replaced := "tag[]='[0,1]'\n[tag.0.1]\nk=true\n[tag.0]\nx=1\n"
  unless (parseDocument ctx (Ini.decode replaced)).lookup "tag" ==
      some (.indexed [.section [("x",.str "1")]]) do
    throw (IO.userError "replacement must discard the old nested section marks")
  let dates ← Runtime.fileDates (parseDocument ctx (Ini.decode
    "before[]='[1,false,null]'\nbefore[]='[\"2024-01-01\"]'\nbefore[]='[]'\n"))
  let (prepared,failed) := Validation.prepareInput dates
  let original : Value := .array [.num 1,.bool false,.null]
  unless !failed && prepared.bindings == [("before",.array []),
      ("before",.text "2024-01-01T00:00:00.000Z"), ("before",original)] &&
      (Validation.cleanEvents ctx .user prepared).2.length == 4 do
    throw (IO.userError "one diagnostic pair per invalid nested date")
  let changed := {dates with bindings := [("before",Value.array [.str "changed"])]}
  unless (Validation.prepareInput changed).1.bindings == [("before",.text "changed")] do
    throw (IO.userError "a new array must not reuse an older date view")
  for (v,n) in [(Value.array [.null],0),(.array [],0),(.array [.arr [.str "7"]],7)] do
    let .ok (.number got) := Validation.check ctx .user "depth" v |
      throw (IO.userError "array number conversion failed")
    unless got == .fromInt n do throw (IO.userError "incorrect array number")

-- workspaces/config/test/index.js "umask", nopt.clean and config set.
private def checkNumeric (ctx : Context) : IO Unit := do
  for n in [0:512] do
    let .ok got := Validation.check ctx .user "umask" (.number ⟨(n : Int) * 10 + 9,1⟩) |
      throw (IO.userError "permission floor rejected")
    unless got == .number (.fromInt n) do throw (IO.userError "permission floor")
  for bad in [Value.number ⟨-1,10⟩,.number 512,.text "0",.text "0o8",.text "0O1",.flag true,
      .infinity,.negativeInfinity,.array [.num 1]] do
    let .error why := Validation.check ctx .user "umask" bad |
      throw (IO.userError "bad permission accepted")
    unless why == .single "octal number in range 0o000..0o777 (0..511)" do
      throw (IO.userError "permission warning")
  let .ok first := Validation.check ctx .user "umask" (.text " 07777\t") |
    throw (IO.userError "octal input rejected")
  unless first == .number 4095 do throw (IO.userError "octal value")
  let .error _ := Validation.check ctx .user "umask" first |
    throw (IO.userError "permission bits not rechecked")
  let numbers := [Value.infinity,.negativeInfinity,.null,.number 0]
  let some values := Validation.validatedIndexed "depth" numbers |
    throw (IO.userError "numeric array was removed")
  unless values.values == numbers && values.render == "Infinity,-Infinity,,0" &&
      values.json == .arr [.null,.null,.null,.num 0] &&
      Export.encode values == "Infinity\n\n-Infinity\n\n\n\n0" do
    throw (IO.userError "signed infinity in numeric array projections")
  let some outer := Validation.validatedIndexed "depth" [values,.emptyList,.number 1] |
    throw (IO.userError "nested numeric array was removed")
  unless outer.render == "Infinity,-Infinity,,0,1" && outer.values == [values,.number 1] do
    throw (IO.userError "nested array lost a non-finite element")
  let envCtx := { ctx with env := [("VNPM_DIGITS","7")] }
  for key in ["depth", "fetch-retries"] do
    let raw := Value.text "${VNPM_DIGITS}"
    unless field envCtx key raw == .number 7 do throw (IO.userError "numeric scalar expansion")
    let .error _ := Validation.check envCtx .user key raw |
      throw (IO.userError "validation repeated environment expansion")

private def checkProduction : IO Unit := do
  let omitDev := Dependencies.setList {} "omit" [.text "dev"]
  let includeDev := Dependencies.setList {} "include" [.text "dev"]
  let first := ({} : Layers).set .global omitDev
  let late := Dependencies.flatten (first.set .cli includeDev)
  unless late.productionEnv && !(late.values "omit").contains (.text "dev") do
    throw (IO.userError "later include lost the production environment")
  let same := Dependencies.flatten (({} : Layers).set .cli
    (Dependencies.setList includeDev "omit" [.text "dev"]))
  unless !same.productionEnv && !(same.values "omit").contains (.text "dev") do
    throw (IO.userError "inclusion at the same source lost precedence")
  let broken : Layer := {bindings := [("user-agent",.flag false)]}
  let stopped := Dependencies.flatten ((({} : Layers).set .user broken).set .project omitDev)
  let after := Dependencies.flatten (first.set .user broken)
  unless stopped.flattenFailure == some "value.replace is not a function" &&
      after.flattenFailure == stopped.flattenFailure && !stopped.productionEnv &&
      after.productionEnv do
    throw (IO.userError "production state did not stop at the first setup failure")
  let defaultsOnly := Dependencies.flatten (({} : Layers).set .defaults omitDev)
  unless !defaultsOnly.productionEnv && defaultsOnly.values "omit" == [.text "dev"] do
    throw (IO.userError "default omission was treated as a flattener")

def run : IO Unit := do
  checkProduction
  checkUrls
  checkDomainTable
  -- test/lib/commands/config.js "config get private key", "config redacted values".
  let ctx : Context := ⟨"/app", "/home/test", "/app/npm", "/usr/bin/node", [], []⟩
  checkNumeric ctx
  -- nopt validates literal choices by type, after trimming input strings.
  for (key,options) in domains do
    for option in options do
      unless enumMember key options (.text option) &&
          !enumMember key options (.array [.str option]) &&
          !enumMember key options (.indexed [.value (some (.str option))]) do
        throw (IO.userError "enumeration accepted an array")
  for n in [1,2,3] do
    let .ok _ := Validation.check ctx .user "lockfile-version" (.number (.fromInt n)) |
      throw (IO.userError "invalid numeric literal")
    let .ok _ := Validation.check ctx .user "lockfile-version" (.text ("  " ++ toString n ++ "\t")) |
      throw (IO.userError "untrimmed lock version")
    let .error _ := Validation.check ctx .user "lockfile-version" (.array [.num (.fromInt n)]) |
      throw (IO.userError "array masquerading as a lock version")
  checkIndexed ctx
  checkNested ctx
  let initial := ({} : Layers).set .defaults (defaults ctx)
  -- @npmcli/config loadEnv and parse-field.js split at double newlines.
  let inputs := {ctx with env := [("npm_config_ca","first"), ("npm_config_tag","middle"),
    ("NPM_CONFIG_CA"," \n\nleft\n\nnull\n\n "), ("npm_config_TAG","")]}
  let env := environmentLayer inputs
  unless env.keys == ["ca","tag"] && env.declaredKeys == some ["ca","tag"] &&
      env.bindings == [("tag",.text "middle"),("ca",.text "null"),("ca",.text "left")] do
    throw (IO.userError "repeated environment names or trimmed list boundaries")
  let (checked, diagnostics) := Validation.clean inputs .env env
  let cfgEnv := initial.set .env checked
  unless diagnostics == [] && cfgEnv.render "ca" == "left," &&
      checked.asJson "ca" .env == .arr [.str "left",.null] do
    throw (IO.userError "validated null list slot")
  let alias := environmentLayer {ctx with env := [("opt","tag"), ("npm_config_${opt}","a"),
    ("npm_config_tag","b")]}
  unless alias.declaredKeys == some ["${opt}","tag"] && alias.bindings == [("tag",.text "b")] do
    throw (IO.userError "declaration spelling must survive environment interpolation")
  -- workspaces/config/lib/index.js loadDefaults, #loadFile and save.
  let frozen := loadLayer initial .project {bindings := [("globalconfig", .null),
    ("global-ignore-file", .null), ("userconfig", .sequence [some (.str "here")])]}
  let later := resolvePaths (loadLayer frozen .user {bindings := [("globalconfig",.text "/next")]})
  unless later.read .defaults "globalconfig" == some .null &&
      later.read .defaults "global-ignore-file" == some .null &&
      later.read .user "globalconfig" == some (.text "/next") &&
      later.get "globalconfig" == some (.text "/next") do
    throw (IO.userError "explicit null path lost after a later assignment")
  let .ok (.unreadable .null) := Runtime.fileTarget frozen "globalconfig" |
    throw (IO.userError "null unexpectedly evaluated the prefix getter")
  let .ok (.unreadable (.sequence _)) := Runtime.fileTarget frozen "userconfig" |
    throw (IO.userError "the array must not be treated as a pathname")
  let .error reason := Runtime.fileArgument (.record true []) |
    throw (IO.userError "unprintable path did not stop loading")
  let rejected : Layer := {rejectedPath := some (.flag true)}
  unless reason == Validation.conversionError &&
      (ConfigCommand.rejectedWrite initial rejected false).any
        (fun r => r.exitCode == 1 && r.errorCode == "ERR_INVALID_ARG_TYPE") &&
      (ConfigCommand.rejectedWrite initial rejected true).any (·.exitCode == 0) do
    throw (IO.userError "read and save failures must remain distinct")
  -- @npmcli/config checks the literal prefix before #loadObject expands keys.
  for (raw,expected) in [("prefix=false",false), ("prefix=null",false), ("prefix=",false),
      ("prefix",true), ("prefix[]=false",true), ("prefix=0",true),
      ("prefix=${EMPTY}",true), ("${KEY}=./child",false),
      ("prefix=./child\nprefix=false",false), ("[prefix]\nx=y",true)] do
    unless (Ini.decode raw).declaredPrefix == expected do
      throw (IO.userError s!"unexpected project prefix notice for {raw}")
  let project : Layer := {
    declaredPrefix := true, path := some "project/.npmrc"
    bindings := [("production",.flag true)]}
  let messages := loadMessages (initial.set .project project) [] ["cli"] (some "workspace")
  unless messages == [.warning "cli", .warning "workspace", .projectPrefix "project/.npmrc",
      .warning "config production Use `--omit=dev` instead."] do
    throw (IO.userError "project config message order")
  let source := "tag[]=left\ntag=right\nca=\"a\\n\\nb\"\n[tools]\ny=z\n"
  let layer : Layer := { bindings := parseDocument ctx (Ini.decode source) }
  let mixed := initial.set .user layer
  unless layer.keys == ["tag","ca","tools"] && mixed.render "tag" == "left,right" &&
      mixed.values "ca" == [.text "a",.text "b"] &&
      mixed.publicJson.get "tools" == .obj [("y",.str "z")] &&
      mixed.get "y" == none && mixed.readFailure "tools" do
    throw (IO.userError "section scope, display and arrays")
  let failed ← ConfigCommand.get {ctx, config := mixed, paths := ⟨"/app","/custom"⟩} ["tag","tools"]
  unless failed.exitCode == 1 && failed.stdout.isEmpty && failed.stderr.contains Validation.conversionError do
    throw (IO.userError "non-convertible section wrote output")
  let rawArray : Value := .array [.num 1,.bool false,.null,.str "last"]
  unless rawArray.render == "1,false,,last" && rawArray.json.render == "[1,false,null,\"last\"]" &&
      Value.ofJson rawArray.json == rawArray && Value.ofJson (.arr [.bool true]) != Value.ofJson (.arr [.num 1]) &&
      Value.ofJson (.obj [("x",.null),("y",.null)]) != Value.ofJson (.obj [("y",.null),("x",.null)]) do
    throw (IO.userError "ordered structured value equality")
  let ctx' := {ctx with env := [("KEY","tag"),("item","next")]}
  let inputs := "tag[]=a\ncolor=true\n${KEY}[]=${item}\nca[]=${item}\n"
  unless parseDocument ctx' (Ini.decode inputs) ==
      [("ca",.array [.str "next"]),("color",.flag true),("tag",.array [.str "${item}"])] do
    throw (IO.userError "expanded names replace in place, only list types expand array entries")
  let invalid : Layer := {bindings := [("all",.flag true),("tag",.record true []),("depth",.text "abc")]}
  let (copy, stopped) := Validation.prepareFile invalid
  unless stopped && copy.bindings == [("depth",.text "abc")] &&
      (Validation.validatedArray "tag" []).isNone &&
      Validation.validatedArray "ca" [] == some (.array []) do
    throw (IO.userError "first invalid section and empty array handling")
  let cfg := resolvePaths (initial.set .user {
    bindings := [("prefix", .text "/custom"), ("//registry/:_authToken", .text "dummy-credential"),
      ("proxy", .text "https://demo:dummy-credential@proxy.test/")] })
  unless defaultEntries.length == 191 && CLI.configKeys == defaultEntries.map Prod.fst &&
      cfg.string "globalconfig" == "/custom/etc/npmrc" && cfg.values "workspace" == [] &&
      cfg.render "cache-max" == "Infinity" && cfg.render "missing" == "undefined" do
    throw <| IO.userError "default configuration"
  for key in ["_unknown", "password", "username", "//registry/:_authToken", "proxy"] do
    let result ← ConfigCommand.get {ctx, config := cfg, paths := ⟨"/app","/custom"⟩} ["tag", key]
    unless result.exitCode == 1 && result.stdout.isEmpty && !result.stderr.contains "dummy-credential" do
      throw <| IO.userError "leaked value from mixed query"
  unless !cfg.publicJson.render.contains "dummy-credential" &&
      ConfigCommand.displayValue "_password" (.str "dummy-credential") == "_password = (protected)" &&
      redact "https://user:pass@example.test/" == "https://user:***@example.test/" &&
      redact "id 01234567-89ab-cdef-0123-456789abcdef" == "id ***" &&
      redact ("npm_" ++ String.ofList (List.replicate 36 'x')) == "npm_***" &&
      redact "npm_short" == "npm_short" do throw <| IO.userError "redaction"
  unless url? "HTTPS://EXAMPLE.ORG:443" == some "https://example.org/" &&
      url? "http://host:8080/p" == some "http://host:8080/p" &&
      (url? "invalid").isNone do throw <| IO.userError "registry URL"
  -- test/lib/commands/config.js list and listJson use different key orders.
  let printed := ["a+","A","AA","a","aA","a.1","a/","a1","a_","a-","aa","Aa","a:","a*","a|","a0"]
  unless sortKeys printed == ["a","A","a_","a-","a:","a.1","a*","a/",
      "a+","a|","a0","a1","aa","aA","Aa","AA"] do
    throw (IO.userError "English punctuation and case order")
  let numeric := (({} : Layers).set .user {
    bindings := [("2",.text "two"),("name",.text "before"),("4294967294",.text "last")] }).set .cli {
    bindings := [("11",.text "eleven"),("name",.text "after"),("01",.text "one")] }
  unless numeric.publicJson.fields.map Prod.fst == ["2","11","4294967294","01","name"] &&
      numeric.publicJson.get "name" == .str "after" do
    throw (IO.userError "numeric indices across configuration layers")
  let warning := Notice.message "publishConfig" "key:"
  unless warning.1 == "" && warning.2.startsWith "Unknown publishConfig config \"\" (key:)." &&
      (Notice.message "env" "a:b:c").1 == "c" do
    throw (IO.userError "scoped key in queued config warning")
  IO.println "Configuration defaults, retrieval and protected field tests passed."

end Tests.ConfigRead
