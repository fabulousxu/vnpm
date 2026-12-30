import Vnpm.Config.Input
import Vnpm.Config.Agent
import Vnpm.Config.Validation
import Vnpm.Config.Export

open Vnpm.Config

namespace Tests.Config

private def check [BEq α] [Repr α] (label : String) (got expected : α) : IO Unit := do
  unless got == expected do
    throw <| IO.userError s!"{label}: expected {repr expected}, got {repr got}"

-- test/lib/cli/global-prefix.js, "expands ... without regard to case on Windows".
private def windowsPrefix : IO Unit := do
  let ctx : Context := {
    cwd := "C:\\test", appRoot := "C:\\npm", home := "C:\\Users\\test", nodeExe := "C:\\node\\node.exe"
    env := [("NPM_TEST_GLOBAL_PREFIX","D:\\MixedCase"), ("pkg","leaf"),
      ("NESTED","${pkg}"), ("pReFiX"," ${Npm_Test_Global_Prefix} ")] }
  let doc := Ini.decode "prefix=${Npm_Test_Global_Prefix}\n"
  let some (.str raw) := doc.entries.lookup "prefix" | throw (IO.userError "missing npmrc prefix")
  check "Windows npmrc prefix" (ctx.windowsField raw) "D:\\MixedCase"
  let host := if System.Platform.isWindows then ctx else {ctx with cwd := "/test"}
  let expected := if System.Platform.isWindows then "D:\\MixedCase" else "/test/${Npm_Test_Global_Prefix}"
  check "host npmrc prefix" ((parseDocument host doc).lookup "prefix") (some (.text expected))
  check "Windows environment prefix" ctx.windowsPrefix "D:\\MixedCase"
  check "Windows prefix without override" ({ ctx with env := [] }.windowsPrefix) "C:\\node"
  check "Windows exact environment spelling" (ctx.windowsField "${NPM_TEST_GLOBAL_PREFIX}") "D:\\MixedCase"
  check "Windows composite fields" (ctx.windowsField "${Npm_Test_Global_Prefix}/${PKG?}") "D:\\MixedCase\\leaf"
  check "Windows unknown required spelling" (ctx.windowsField "${MiSs}") "C:\\test\\${MiSs}"
  check "Windows unknown optional" (ctx.windowsField "child${MiSs?}") "C:\\test\\child"
  check "Windows escaped optional" (ctx.windowsField "\\${Pkg?}") "C:\\test\\${Pkg?}"
  check "Windows paired backslashes" (ctx.windowsField "dir\\\\${Pkg}") "C:\\test\\dir\\leaf"
  check "Windows no second interpolation" (ctx.windowsField "${Nested}") "C:\\test\\${pkg}"
  check "Windows first matching entry" ({ ctx with env := [("Key","first"), ("KEY","second")] }.windowsField
    "${KEY}") "C:\\test\\first"
  check "POSIX case-sensitive name" (interpolate ctx.env raw) "${Npm_Test_Global_Prefix}"

def run : IO Unit := do
  windowsPrefix
  -- config/lib/index.js validate, nopt validateBoolean after parse-field.
  for input in ["0.0", "+0", "0x0", "0b0", "0o0", "-0e42", "-1e-324", "2e-324", "null", "false"] do
    check s!"numeric Boolean {input}" (Validation.coerce (some .switch) "save" (.text input)) (.flag false)
  for input in ["0x", "0x1", "3e-324", "-3e-324", "Infinity", "1e400", "FALSE", "0x0p"] do
    check s!"nonzero or other {input}" (Validation.coerce (some .switch) "save" (.text input)) (.flag true)
  -- lib/commands/{install,ci}.js read validated ignore-scripts for
  -- root events. Arborist reify and rebuild read the cached flat value.
  let raw := ({} : Layers).set .project {bindings := [("ignore-scripts",.text "0")]}
  let validated := raw.set .project {bindings := [("ignore-scripts",.flag false)]}
  for cmd in ["install","ci","rebuild","version","pack"] do
    let opts := validated.scriptOptions raw cmd
    check "validated root decision" (opts.flag "ignore-scripts") false
    check "cached package decision" opts.ignorePackageScripts true
  for cmd in ["link","find-dupes"] do
    check "Config.set refresh" (validated.scriptOptions raw cmd).ignorePackageScripts false
  let disabled := raw.set .cli {bindings := [("ignore-scripts",.flag true)]}
  check "validated ignore always wins" (disabled.scriptOptions validated "install").ignorePackageScripts true
  let allow := validated.set .cli {bindings := [("ignore-scripts",.flag false)]}
  check "explicit override wins at load" (allow.scriptOptions allow "install").ignorePackageScripts false
  let scriptRaw := raw.set .project {bindings := [
    ("strict-allow-scripts",.text "0.0"), ("foreground-scripts",.text "0")]}
  let scriptCfg := validated.set .project {bindings := [
    ("strict-allow-scripts",.flag false), ("foreground-scripts",.flag false)]}
  for cmd in ["install","ci","update","rebuild","prune","exec","diff"] do
    let opts := scriptCfg.scriptOptions scriptRaw cmd
    check "flat strict review" opts.strictScriptReview true
    check "flat script output" opts.foregroundPackageScripts true
    check "validated strict setting" (opts.flag "strict-allow-scripts") false
  check "pack reads explicit foreground" (scriptCfg.scriptOptions scriptRaw "pack").foregroundPackageScripts false
  for cmd in ["link","find-dupes"] do
    let opts := scriptCfg.scriptOptions scriptRaw cmd
    check "strict after config change" opts.strictScriptReview false
    check "foreground after config change" opts.foregroundPackageScripts false
  -- definitions.js flattens the user agent one global replacement at a time.
  let original := "a{Npm-version}b{npm-version}c"
  for (value, expected) in [("$$", "a$b$c"), ("$1", "a$1b$1c"), ("$&", original),
      ("$`", "aaba{Npm-version}bc"), ("$'", "ab{npm-version}cbcc")] do
    check s!"agent replacement {value}" (Agent.replace original "npm-version" value) expected
  check "agent substitution order"
    (Agent.render " {npm-version} " (Agent.variables "v1" "{node-version}/$$/{arch}" "linux" "x64" false ""))
    "{node-version}/$/x64"
  -- workspaces/config/test/definitions/definitions.js: user-agent, workspaces derived
  let originalAgent := ({} : Layers).set .defaults
    { bindings := [("user-agent",.text "{npm-version}"),("npm-version",.text "installed")] }
  let ver := (originalAgent.set .project {bindings := [("npm-version",.text "from-project")]})
    |>.set .env { bindings := [("npm-version",.text "from-env")] }
  check "ordinary version lookup" (ver.string "npm-version") "from-env"
  check "agent callback at defaults" (Agent.npmVersion ver) "installed"
  check "template cannot see a later override"
    (Agent.npmVersion (ver.set .project {bindings := [("user-agent",.text "app"),
      ("npm-version", .text "here")]})) "here"
  for (k,v) in [("user-agent",Value.text "app"),("workspace",.emptyList),("workspaces",.flag false)] do
    check "own key triggers callback even if false"
      (Agent.npmVersion (ver.set .cli {bindings := [(k,v)]})) "from-env"
  check "no callback" (Agent.visibleVersion {} priority) none
  check "agent suffix starts after the complete token"
    (Agent.replace "é{npm-version}🍋" "npm-version" "$'") "é🍋🍋"
  -- workspaces/config/test/index.js "finding the global prefix".
  let host : Context := {
    cwd := "/test/repo", appRoot := "/opt/npm", nodeExe := "/opt/node/bin/node"
    home := "/home/u", env := [("DESTDIR","../stage"),("PREFIX","")] }
  check "empty override, relative staging" (host.rawPrefix false) "../stage/opt/node"
  check "prefix after resolution" (host.prefixFor false) "/test/stage/opt/node"
  check "win32 ignores staging" (host.rawPrefix true) "/opt/node/bin"
  -- loadGlobalPrefix applies the host dirname before interpolation and resolution.
  for (path, expected) in [("", "."), ("node///", "."), ("./node", "."),
      ("../bin/../node", "../bin/.."), ("a//bin//node///", "a//bin/"), ("//x", "//"),
      ("///x", "//"), ("//", "/"), ("/x", "/"), ("/🍋/工具", "/🍋")] do
    check s!"POSIX dirname of {path}" (Path.dirname path) expected
  let relative := { host with nodeExe := "relative/./bin/node", env := [] }
  check "raw dot spelling" (relative.rawPrefix false) "relative/."
  check "platform override uses host dirname" (relative.rawPrefix true) "relative/./bin"
  check "resolve after dirname" (relative.prefixFor false) "/test/repo/relative"
  let custom := { host with env := [("PREFIX"," ~/${DESTDIR}/../leaf "),("DESTDIR","build")] }
  check "override before staging" (custom.prefixFor false) "/home/u/leaf"
  check "relative home" (Path.resolveField "/base/cwd" "../user" "~/bin" false) "/base/user/bin"
  check "win32 home marker on POSIX host" (Path.resolveField "/cwd" "/home" "~\\bin" true) "/home/bin"
  check "literal backslash" (Path.resolveField "/cwd" "/home" "~\\bin" false) "/cwd/~\\bin"
  check "leading parent segments" (Path.staged "../a/../../.." "/usr") "../../../usr"
  check "root escape is clamped" (Path.staged "/../a/../../.." "/usr") "/usr"
  -- lib/npm.js globalDir and config/test/index.js platform overrides.
  let drives := [("=D:", "D:\\cache\\work")]
  check "drive-relative input" (WinPath.resolve "C:\\app" drives ["d:pkg"]) "d:\\cache\\work\\pkg"
  check "unknown drive directory" (WinPath.resolve "C:\\app" drives ["F:pkg"]) "F:\\pkg"
  check "fixed suffix" (WinPath.resolve "C:\\app" drives ["x:/prior","D:\\pkg","..","item"]) "D:\\item"
  check "share root" (WinPath.absolute "//server/share/dir" "../../../etc") "\\\\server\\share\\etc"
  let unc := "\\\\server\\share"
  check "UNC cwd unchanged" (WinPath.resolve unc [] ["."]) unc
  check "UNC relative fallback" (WinPath.resolve unc [] ["d:dir","../../pkg"]) "d:..\\pkg"
  check "UNC drive only" (WinPath.resolve unc [] ["D:"]) "D:"
  check "drive entry overrides UNC cwd" (WinPath.resolve unc drives ["d:..\\app"]) "d:\\cache\\app"
  check "empty drive entry" (WinPath.resolve unc [("=C:","")] ["C:..","bin"]) "C:..\\bin"
  check "explicit path overrides drive" (WinPath.resolve unc drives ["D:\\abs","d:child"]) "d:\\abs\\child"
  check "share ancestry" (WinPath.ancestors "\\\\host\\share\\a\\b")
    ["\\\\host\\share\\a\\b","\\\\host\\share\\a","\\\\host\\share\\"]
  check "namespace ancestry" (WinPath.ancestors "\\\\?\\C:\\top\\child")
    ["\\\\?\\C:\\top\\child","\\\\?\\C:\\top","\\\\?\\C:\\"]
  check "namespace resolution" (WinPath.absolute "//?/C:/a" "..") "\\\\?\\C:"
  check "empty dirname" (WinPath.parent "") "."
  check "relative dirname" (WinPath.ancestors "node.exe") ["node.exe", "."]
  check "drive relative dirname" (WinPath.ancestors "D:node.exe") ["D:node.exe", "D:"]
  check "mixed spelling" (WinPath.parent "D:/app\\\\config/..\\node.exe") "D:/app\\\\config/.."
  check "unc root" (WinPath.ancestors "//server//共享/app/")
    ["//server//共享/app/","//server//共享/"]
  check "unc missing share" (WinPath.ancestors "//server") ["//server","/"]
  let paths : Paths := ⟨"D:\\my project", "C:\\node"⟩
  check "windows root" (paths.modulesFor true false) "D:\\my project\\node_modules"
  check "windows root -g" (paths.modulesFor true true) "C:\\node\\node_modules"
  check "POSIX root -g" (Paths.modulesFor ⟨"/local","/global"⟩ false true) "/global/lib/node_modules"
  -- config/lib/umask.js requires digits after the base marker.
  for value in ["0", "0o", "08", "0o9", "00a", "08.2", "-1", "0O7", ""] do
    check ("invalid mask " ++ value) (Umask.parse value) none
  for (s,n) in [("00",0),("01",1),("0o755",493),("0777",511),("01000",512),("777",777)] do
    check ("valid mask " ++ s) (Umask.parse s) (some n)
  for n in [0:1025] do
    check ("mask range " ++ toString n) (Umask.inRange n) (n < 512 : Bool)
  -- Text crosses the JavaScript Number boundary after base selection.
  for (s, expected) in [("9007199254740991","9007199254740991"),
      ("9007199254740993","9007199254740992"), ("9007199254740995","9007199254740996"),
      ("1000000000000000128","1000000000000000100"), ("0o777777777777777777777777","4.722366482869645e+21"),
      ("007777777777777777771","144115188075855870")] do
    check ("mask conversion " ++ s) (field host "umask" (.text s)).render expected
  for s in ["1" ++ String.ofList (List.replicate 405 '0'), "0o" ++ String.ofList (List.replicate 400 '7')] do
    check "mask overflow" (field host "umask" (.text s)) .infinity
    check "mask malformed suffix" (field host "umask" (.text (s ++ "!"))) (.text (s ++ "!"))
  for n in [:512] do
    check "permission value" (Umask.read (if n == 0 then "00" else toString n)) (.number (.fromInt n))
  -- Exhaust every presence pattern independently of the loader's discovery order.
  let sources := [Source.defaults, .builtin, .global, .user, .project, .env, .cli]
  for mask in [0:128] do
    let mut layers : Layers := {}
    let mut expected := none
    for (s, n) in sources.zipIdx do
      if mask.testBit n then
        let v := Value.text s.label
        layers := layers.set s { bindings := [("x", v)] }
        expected := some (s, v)
    check s!"priority mask {mask}" (layers.find "x") expected
    check "missing" (layers.get "y") none
  let config := ({} : Layers).set .user { bindings := [("enabled", .flag true), ("key", .text "x")] }
  let override := config.set .env { bindings := [("enabled", .flag false), ("key", .null)] }
  check "negative override" (override.flag "enabled") false
  check "explicit null" (override.find "key") (some (.env, .null))

  -- workspaces/config/test/env-replace.js
  let env := [("foo", "bar"), ("bar", "baz"), ("more", "${foo}"), ("slash", "\\")]
  for (s, want) in [("${foo}", "bar"), ("${foo?}", "bar"), ("${foo}${bar}", "barbaz"),
      ("${foo?}${baz?}", "bar"), ("\\${foo}", "${foo}"), ("\\\\${foo}", "\\bar"),
      ("\\\\\\${foo}", "\\${foo}"), ("${baz}", "${baz}"), ("\\${baz}", "${baz}"),
      ("\\\\${baz}", "\\${baz}"), ("\\${foo?}", "${foo?}"), ("\\\\${foo?}", "\\bar"),
      ("${baz?}", ""), ("\\${baz?}", "${baz?}"), ("\\\\${baz?}", "\\"),
      ("${more}", "${foo}"), ("${slash}${foo}", "\\bar"), ("${", "${")] do
    check "env replacement" (interpolate env s) want
  -- A malformed marker preserves its own backslashes and does not
  -- prevent a complete marker inside its body from being recognized.
  check "nested malformed references" (interpolate env "\\${a?${foo}x${bar??}") "\\${a?barx${bar??}"
  check "empty and optional" (interpolate env "${}${?}${?${missing?}}") "${}${?}${?}"
  check "verbatim inserted references" (interpolate env "${more}${slash}${more}") "${foo}\\${foo}"
  check "literal and invalid plan"
    (Interpolation.split "a${${foo?}/${x?y}").toList
    [.text "a${",.text "",.field "foo" "" none,.text "/${",.text "x?y}"]
  for pairs in [0,1,2,3,8,257,4096] do
    let half := String.ofList (List.replicate pairs '\\')
    check "even escape run" (interpolate env (half ++ half ++ "${foo?}")) (half ++ "bar")
    check "odd escape run" (interpolate env (half ++ half ++ "\\${foo?}")) (half ++ "${foo?}")
  -- workspaces/config/lib/index.js loadEnv and set-envs.js
  check "Unicode contextual suffix" (envKey? "NpM_cOnFiG__İΣ") (some "_i\u0307ς")
  check "non-BMP and separators" (envKey? "npm_config_𐐀_Σ") (some "𐐨-σ")
  check "preserve scoped spelling" (envKey? "npm_config_//Ex.invalid/:İ_Σ") (some "//Ex.invalid/:İ_Σ")
  -- @npmcli/config #loadObject applies the inherited setters in source order.
  let expanded := { host with env := [("G", "globalconfig"), ("K", "tag"),
    ("V", " ${inner} "), ("inner", "next")] }
  let decoded := Ini.decode "${G}=first\n${K}=old\nmessage=mid\nglobalconfig=second\ntag=${V}\n"
  check "decoded alias, no retrim or second scan" ((parseDocument expanded decoded).lookup "tag")
    (some (.text " ${inner} "))
  check "both dynamic writes, last first" (((parseDocument expanded decoded).filter
    (·.1 == "globalconfig")).map Prod.snd) [.text "/test/repo/second", .text "/test/repo/first"]
  check "missing expanded spelling" ((parseDocument expanded decoded).lookup "${K}") none
  check "dynamic writes with numeric names"
    (orderedAssignments [("9", .str "old"), ("global-ignore-file", .str "one"), ("message", .null),
      ("0", .bool true), ("global-ignore-file", .str "two"), ("9", .str "new"), ("message", .bool false)])
    [("0", .bool true), ("9", .str "new"), ("global-ignore-file", .str "one"),
      ("message", .bool false), ("global-ignore-file", .str "two")]
  check "mixed case export" (Export.envName "İΣ-AΣ") "npm_config_i\u0307ς_aς"
  check "mismatched prefix" (envKey? "npm_confİg_foo") none
  check "empty key" (envKey? "NPM_CONFIG_") (some "")
  check "merged normalized environment keys"
    (environmentFields [("npm_config_PACKAGE_LOCK","false"),("npm_config_TAG","latest"),
      ("NPM_CONFIG_package_lock","true"),("npm_config_package_locK","")])
    [("package-lock",.str "true"),("tag",.str "latest")]
  check "env key normalization" (envKey? "Npm_CONFIG__AUTH_TOKEN") (some "_auth-token")
  check "scoped key" (envKey? "npm_config_//r/:_authToken") (some "//r/:_authToken")
  check "project walk" (Path.ancestors "/a/b/../c") ["/a/c", "/a", "/"]
  check "above root" (Path.absolute "/" "../../foo/") "/foo"
  let ctx : Context := ⟨"/work", "/users/u", "/app", "/bin/node", env, []⟩
  -- workspaces/config/test/parse-field.js and test/index.js
  let ini := parseFile ctx ("global\nprefix = ~/${foo}/./lib\n; ignore this\n" ++
    "workspace[]=a\nworkspace[]=b\nmessage='x=y'\nkey=a\\#b ; c\n[section]\nglobal=false")
  check "npmrc" ini [("key", .text "a#b"), ("message", .text "x=y"), ("workspace", .text "b"),
    ("workspace", .text "a"), ("prefix", .text "/users/u/bar/lib"), ("global", .flag true)]
  check "last wins" (parseFile ctx "global=false\r\nglobal=true") [("global", .flag true)]
  let manyNumbers := "tag='[1e309,[-1e99999999],null]'\nomit='-1e400'\n"
  let live := parseDocument ctx (Ini.forLoad manyNumbers)
  check "signed overflow in lists" (live.lookup "tag")
    (some (.indexed [.infinity false,.nested [.infinity true],.value (some .null)]))
  check "signed overflow in a list option" (live.lookup "omit") (some .negativeInfinity)
  check "serialize nonfinite fields" (Ini.encode (Ini.decode manyNumbers))
    "tag[]=null\ntag[]=[null]\ntag[]=null\nomit=null\n"
  check "underflow is zero" (parseFile ctx "omit='-1e-324'") [("omit",.number ⟨0,0⟩)]
  check "plain exponent text" (parseFile ctx "tag=1e309") [("tag",.text "1e309")]
  check "malformed exponent" (parseFile ctx "tag='1e+'") [("tag",.text "1e+")]
  check "project fallback" (localBase "/cwd" none [⟨"/cwd", false, false⟩]) "/cwd"
  -- node_modules/ini/lib/ini.js and workspaces/config/test/index.js.
  let escaped := "[a\\.b]\nx=first\n[a\\.b.child]\nz=1\n[a\\.b]\ny=second\n"
  let nested := Ini.decode escaped
  check "escaped parent retains sub-section" nested.entries
    [("a.b", .obj [("x", .str "first"), ("y", .str "second"), ("child", .obj [("z", .str "1")])])]
  check "child emitted after parent" (Ini.encode nested) "[a\\.b]\nx=first\ny=second\n\n[a\\.b.child]\nz=1\n"
  check "child before escaped parent" (Ini.encode (Ini.decode "[a\\.b.child]\nz=1\n[a\\.b]\nx=2"))
    "[a\\.b]\nx=2\n\n[a\\.b.child]\nz=1\n"
  check "array promotion" (Ini.decode "key=one\nkey[]=two\nkey=last").entries
    [("key",.arr [.str "one",.str "two",.str "last"])]
  check "quoted JSON" (Ini.decode "v='[true,null,\"#\",0.1]'\n").entries
    [("v",.arr [.bool true,.null,.str "#",.num ⟨1,1⟩])]
  check "preserve invalid JSON body" (Ini.scalar "'[a'") (.str "[a")
  check "malformed section remains a key" (Ini.encode (Ini.decode "[bad]]\nx=2\n")) "\"[bad]]\"=true\nx=2\n"
  check "empty key and empty section" (Ini.encode (Ini.decode "=no\n  =yes\n[]\nx=1\n")) "=yes\n"
  check "non-ASCII trim" (Ini.encode (Ini.decode "\uFEFFk\u00a0=\u2003z\u3000#hi")) "k=z\n"
  let holes := Ini.decode "a[]=null\n[a]\n4=last\n2=filled\n"
  check "array index assignment" holes.entries
    [("a", .arr [.null,.null,.str "filled",.null,.str "last"])]
  check "distinguish holes and null" (Ini.encode holes)
    "a[]=null\na[]=undefined\na[]=filled\na[]=undefined\na[]=last\n"
  check "array index as nested parent" (Ini.encode (Ini.decode "a[]=one\n[a.1.b]\nx=2\n"))
    "a[]=one\na[]={\"b\":{\"x\":\"2\"}}\n"
  check "array length truncates gaps" (Ini.encode (Ini.decode "a[]=x\n[a]\nlength=6\nlength=2"))
    "a[]=x\na[]=undefined\n"
  -- ini.decode in workspaces/config loadFile distinguishes holes and own null values.
  let setting := some "Cannot set properties of null (setting 'child')"
  let reading := some "Cannot convert undefined or null to object"
  for raw in ["a=null\n[a.child]\nx=1", "a[]=null\n[a.0.child]\nx=1",
      "a='{\"x\":null}'\n[a.x.child]\nx=1", "a.b=null\n[a.b.child]\nx=y"] do
    check "explicit null parent" (Ini.decode raw).sparse.error setting
  for raw in ["a=null\n[a.child.more]\nx=1", "a[]=null\n[a.0.b.c]\nx=1",
      "a='{\"x\":[null]}'\n[a.x.0.1.z]\ny=1"] do
    check "explicit null intermediate object" (Ini.decode raw).sparse.error reading
  let vacant := Ini.decode "a[]=one\n[a]\nlength=3\n[a.2.child]\nx=1"
  check "a hole accepts a new child" vacant.sparse.error none
  check "a hole becomes defined" (vacant.sparse.missing ["a"] 2) false
  check "earlier array error wins before regrouping"
    (Ini.decode "a=null\nb[]=1\n[a.child]\ny=x\n[b]\nlength=-1").sparse.error
    (some "Invalid array length")
  check "negative array length" (Ini.decode "a[]=x\n[a]\nlength=-1").sparse.error
    (some "Invalid array length")
  for (raw,n) in [("length[]='[3]'",3), ("length='[null]'",0), ("length[]=true",1),
      ("length='[[\"0x2\"]]'",2), ("length=+3.000",3)] do
    let adjusted := Ini.decode ("a[]=v\n[a]\n" ++ raw)
    check "converted length" adjusted.sparse.error none
    check "resize after conversion" ((Vnpm.Json.obj adjusted.entries).get "a").items.length n
  check "length algebraic overflow" (Ini.decode "a[]=x\n[a]\nlength=4294967296").sparse.error
    (some "Invalid array length")
  check "length inside JS range beyond allocation cap"
    (Ini.decode "a[]=x\n[a]\nlength=4294967295").sparse.error
    (some "npmrc array expansion exceeds the supported size")
  for raw in ["[a.length]\nk=v", "[a.length.more]\ny=2", "[a]\nlength='[[{\"toString\":true}]]'"] do
    check "array length object conversion" (Ini.decode ("a[]=x\n" ++ raw)).sparse.error
      (some "Cannot convert object to primitive value")
  check "large sparse index rejected" (Ini.decode "a[]=x\n[a.4294967294]\nx=1\n").sparse.error
    (some "npmrc array expansion exceeds the supported size")
  check "escaped and dotted names in order" (Ini.encode (Ini.decode "[a\\.b]\n[a.b]\n[a\\.b.z]\ny=z\n"))
    "[a.b.z]\ny=z\n"
  check "dotted name before alias" (Ini.encode (Ini.decode "[a.b]\n[a\\.b]\n[a\\.b.z]\ny=z\n")) ""
  IO.println "Configuration lookup, interpolation and path tests passed."

end Tests.Config
