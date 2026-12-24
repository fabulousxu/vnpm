import Vnpm.Config.Validation
import Vnpm.Config.Before
import Vnpm.CLI.Argv
import Vnpm.Config.Dependencies
import Vnpm.Runtime.Config
import Vnpm.CLI.Diagnostics

namespace Tests.Validation

open Vnpm.Config

/-- @npmcli/config/lib/parse-field.js and nopt Number handling. Keep
    JS option coercion separate from the exact lockfile decimal parser. -/
private def checkNumbers : IO Unit := do
  for (input, expected) in [
      ("9007199254740991", "9007199254740991"), ("9007199254740993", "9007199254740992"),
      ("9007199254740995", "9007199254740996"), ("1000000000000000128", "1000000000000000100"),
      ("0X20000000000001", "9007199254740992"), ("-1.0000000000000001", "-1"),
      ("1.00000000000000011102230246251565404236316680908203125", "1"),
      ("1.00000000000000011102230246251565404236316680908203126", "1.0000000000000002"),
      ("9.9999999999999999", "10"), ("-0.0", "0"), (".50e+2", "50"),
      ("1.7976931348623157e308","1.7976931348623157e+308"),
      ("1.7976931348623159e308","Infinity"), ("-1e100001","-Infinity"),
      ("0e100001","0"), ("1e-100001","0"), ("-2e-324","0"), ("-2.5e-324","-5e-324"),
      ("7e-324","5e-324"), ("0.0000009999999999999999","0.000001")] do
    unless (Numeric.parse? input).map Value.render == some expected do
      throw (IO.userError s!"numeric coercion of {input} expected {expected}")
  unless ["1e","1.e-",".e2","1e1e1","1e99999999999999x","--1","0x+1","0o89","0b2","..."].all
      (Numeric.parse? · |>.isNone) do throw (IO.userError "accepted malformed numeric syntax")
  -- npm config/lib/index.js quotes invalid values with JSON.stringify.
  for value in [Value.infinity, Value.negativeInfinity] do
    let reason := ValidationMessage.single "expected finite"
    unless invalidLines "umask" value "environment" reason ==
        ["invalid config umask=null set in environment", "invalid config Must be expected finite"] do
      throw (IO.userError "invalid number did not use JSON spelling")
  let .ok (.num exact) := Vnpm.Json.parse "9007199254740993" |
    throw (IO.userError "exact decimal parsing")
  unless toString exact == "9007199254740993" do throw (IO.userError "lockfile rounding")
  for n in [:1024] do
    let some v := Vnpm.Binary64.round (2^n) 1 | throw (IO.userError "normal power overflow")
    unless v.significand == 2^52 && v.power == (n : Int) - 52 do
      throw (IO.userError s!"wrong power-of-two spacing at {n}")
  for m in [0,1,2,3,4,5,6,7] do
    let some v := Vnpm.Binary64.round m (2^1075) | throw (IO.userError "subnormal overflow")
    unless v.power == -1074 && v.significand == [0,0,1,2,2,2,3,4][m]! do
      throw (IO.userError s!"subnormal tie rule at {m}")

/-- @npmcli/config's before option, both through the CLI and parse-field. -/
private def checkDates : IO Unit := do
  for s in ["Thu, 01 Jan 1970 00:00:00 GMT", "1-Jan-70 5:30:00 +0530",
      "01 JAN 1970 12:00 am UT", "1 Jan 1970 0:00 Z", "1JAN70 00:00 UTC",
      "1970 Jan 01 05:45 GMT+05:45 (Nepal (local) Time)",
      "December 31, 1969 7:00 PM EST", "Wed Dec 31 16:00:00 1969 PST",
      "1969-12-31 18:00:00 CST", "December 31 1969 24:00 UTC"] do
    unless Before.parse s == some (.utc 0) do
      throw (IO.userError ("wrong zero instant for " ++ s))
  for s in ["Jan 1, 1970", "01 Jan 1970 12:00 AM", "1970-01-01 (UTC)",
            "Jan 1 1970 (nested (time) zone)", "Thu Jan  1 00:00:00 1970"] do
    unless Before.parse s == some (.wall 0) do
      throw (IO.userError ("wrong local clock for " ++ s))
  unless Before.parse "1 January 1970 0:00:00.00199 GMT" == some (.utc 1) &&
      Before.parse "Dec 31 1969 23:59:59.999 UTC" == some (.utc (-1)) &&
      Before.parse "1 Jan 1970 12:00 PM UTC" == some (.utc 43200000) &&
      Before.parse "14 Sep 275760 GMT+24" == some (.utc 8640000000000000) &&
      Before.clip 8640000000000000 == some 8640000000000000 &&
      (Before.clip 8640000000000001).isNone && (Before.clip (-8640000000000001)).isNone do
    throw (IO.userError "date millisecond boundaries")
  for s in ["31 Feb -000001", "Jan 32 1970", "Jan 1 1970 1:00AM", "Jan 1 1970 13:00 PM",
            "Jan 1 1970 24:00:00.001", "Jan 1 1970 00:00:00 CET", "Jan 1 1970 +0530",
            "2024-1-1T12:34Z", "1/1/2024T12:34:56Z", "31 December 2024x", "Feb"] do
    unless (Before.parse s).isNone do throw (IO.userError ("invalid date accepted " ++ s))
  unless (Vnpm.Registry.ReleaseTime.millis "01 Jan 1970 00:00:00 GMT").isNone do
    throw (IO.userError "registry timestamps use ISO format")

/-- lib/npm.js#execCommandClass and lib/base-cmd.js#constructor. -/
private def checkSwitches : IO Unit := do
  let raw := fun entries => ({} : Layers).set .user {bindings := entries}
  let cfg := raw [("usage",.sequence []), ("timing",.text "0"), ("force",.array [.bool true]),
    ("workspace",.record true [("length",.bool false)]), ("global",.array [.bool false])]
  unless cfg.flag "timing" && cfg.flag "usage" && cfg.enabled "force" && !cfg.flag "force" &&
      cfg.isGlobal && !Vnpm.Workspaces.requested cfg do
    throw (IO.userError "config switch coercion before validation")
  for (v, requested) in [(Value.record true [("length",.str "0")],true), (.record true [],false),
      (.sequence [none],true), (.sequence [],false), (.text "",true), (.flag true,false)] do
    unless Vnpm.Workspaces.requested (raw [("workspace",v)]) == requested do
      throw (IO.userError "workspace selection length")
  let empty := raw [("workspace",.null)]
  let all := empty.set .cli {bindings := [("workspaces",.flag true)]}
  let noneSelected := empty.set .cli {bindings := [("workspaces",.flag false)]}
  unless (Vnpm.CLI.workspaceConflict? empty).isNone &&
      (Vnpm.CLI.workspaceError? empty true false).isSome &&
      (Vnpm.CLI.workspaceError? all true false).isNone &&
      (Vnpm.CLI.workspaceConflict? noneSelected).isSome do
    throw (IO.userError "workspace null short-circuit")

/-- workspaces/config/lib/type-defs.js validatePath and nopt's validatePath. -/
private def checkFileTypes (ctx : Context) : IO Unit := do
  let sectionValue : Value := .record true [("x",.str "sample")]
  for k in ["edit-dir","init-module","prefix","provenance-file","userconfig"] do
    let .error message := Validation.check ctx .user k sectionValue |
      throw (IO.userError s!"accepted path section {k}")
    unless message.description == .text "valid filesystem path" &&
        !Validation.primitiveFailure k sectionValue do
      throw (IO.userError s!"path section conversion {k}")
    for path in ["~/folder", "../sibling", "a/../b", "${HOME}/literal", ""] do
      let .ok (.text resolved) := Validation.check ctx .user k (.text path) |
        throw (IO.userError s!"rejected path spelling {path}")
      let expected := if System.Platform.isWindows then WinPath.resolveField ctx.cwd ctx.home ctx.env path
                      else Path.resolveField ctx.cwd ctx.home path false
      unless resolved == expected do throw (IO.userError s!"array path {path} became {resolved}")
  let cfg := fun v => ({} : Layers).set .user {bindings := [("registry",v)]}
  let .ok scope := Vnpm.CLI.registryScope (cfg (.array [.str "https://EXAMPLE.invalid/p/"])) |
    throw (IO.userError "URL string conversion from single-element array")
  unless scope == "//example.invalid/p/" && Validation.primitiveFailure "replace-registry-host" sectionValue &&
      (Vnpm.CLI.registryScope (cfg sectionValue)).toOption.isNone &&
      (Vnpm.CLI.registryScope {}).toOption.isNone do
    throw (IO.userError "registry scope and primitive errors")

/-- loadCLI hands nopt's typed values to #loadObject under the declared
    keys. A later alias can name a different kind of option. -/
private def checkCliNames (ctx : Context) : IO Unit := do
  let ctx := {ctx with env := [("KEY","workspace"),("FILE","globalconfig"),("OTHER","globalconfig")]}
  let key := "${KEY}"
  let (one,_) ← Vnpm.Runtime.cliLayer ctx [(key,.text "null")]
  let (many,_) ← Vnpm.Runtime.cliLayer ctx [(key,.text "false"),(key,.text "true")]
  unless one.asJson "workspace" .cli == .null && one.scalarList .cli "workspace" &&
      many.asJson "workspace" .cli == .arr [.bool true,.bool false] &&
      many.bindings.lookup "workspace" == some (.array [.bool true,.bool false]) &&
      many.declaredKeys == some [key] do
    throw (IO.userError "expanded option scalar, array or property name")
  let (paths,_) ← Vnpm.Runtime.cliLayer ctx [
    ("globalconfig",.text "last"),("scope",.text "before-last"),("${OTHER}",.text "second"),
    ("tag",.text "before-second"),("${FILE}",.text "first")]
  let loaded := loadLayer (({} : Layers).set .defaults (defaults ctx)) .cli paths
  unless loaded.read .defaults "globalconfig" == some (.text "/app/first") &&
      loaded.read .cli "globalconfig" == some (.text "/app/last") &&
      (loaded.atSource .cli).keys == ["tag","globalconfig","scope"] do
    throw (IO.userError "first path must fix the default and the second must fix property order")
  let (blank,_) ← Vnpm.Runtime.cliLayer ctx [("${FILE}",.text "null")]
  let assigned := loadLayer (({} : Layers).set .defaults (defaults ctx)) .cli blank
  unless assigned.read .cli "globalconfig" == none &&
      (assigned.atSource .defaults).unassigned "globalconfig" == false do
    throw (IO.userError "null path was not fixed")

def run : IO Unit := do
  checkSwitches
  checkNumbers
  checkDates
  let ctx : Context := ⟨"/app", "/home/guest", "/npm", "/bin/node", [], ["127.0.0.1","::1"]⟩
  checkCliNames ctx
  checkFileTypes {ctx with env := [("HOME",ctx.home)]}
  -- workspaces/config/lib/definitions/definitions.js getLocalAddresses.
  for value in [Value.null, .text "127.0.0.1", .text "::1"] do
    unless (Validation.check ctx .cli "local-address" value).toOption == some value do
      throw (IO.userError "local address rejected")
  unless (Validation.check ctx .cli "local-address" (.text "192.0.2.1")).toOption.isNone do
    throw (IO.userError "unassigned address accepted")
  let isolated := {ctx with localAddresses := []}
  unless (Validation.check isolated .cli "local-address" .null).toOption == some .null &&
      (Validation.check isolated .cli "local-address" (.text "::1")).toOption.isNone do
    throw (IO.userError "No assigned addresses")
  let invalid : Layer := {bindings := [("local-address", .text "192.0.2.1")]}
  unless (Validation.cleanEvents isolated .cli invalid).2 == [
      [.text "invalid config", .text "local-address=\"192.0.2.1\"", .text "set in command line options"],
      [.text "invalid config", .text "Must be", .null]] do
    throw (IO.userError "Local address raw warning")
  for (settings,reason) in [(isolated, "null"), (ctx, "one of: null, 127.0.0.1, ::1"),
      ({ctx with localAddresses := ["::1"]}, "one of: null, ::1")] do
    let (out, messages) := Validation.clean settings .cli invalid
    unless out.bindings.isEmpty && messages == [
        "invalid config local-address=\"192.0.2.1\" set in command line options",
        "invalid config Must be " ++ reason] do
      throw (IO.userError "Local address choice diagnostic")
  let (layer, problems) := Validation.clean ctx .cli {
    bindings := [("omit", .text "unknown"), ("scopes", .null), ("replace-registry-host", .flag false)] }
  unless problems.length == 2 && layer.bindings.lookup "omit" == some .emptyList &&
      layer.bindings.lookup "replace-registry-host" == some (.text "false") &&
      (layer.asJson "scopes" .cli).render == "[null]" do
    throw (IO.userError "explicit list and mixed-type CLI options")
  let layered := (({} : Layers).set .user {bindings := [("omit", .text "dev")]}).set .cli layer
  unless (layered.values "omit").isEmpty && layered.render "scopes" == "" do
    throw (IO.userError "empty CLI array must shadow inherited list")
  for (s,n) in [("0X10",16),("0b101",5),("0O15",13),("+42",42),("12.",12)] do
    unless (Numeric.parse? s).map Value.render == some (toString n) do
      throw (IO.userError ("numeric option rejected: " ++ s))
  unless ["0x","0o9","0b2","-0x1",".."].all (Numeric.parse? · |>.isNone) do
    throw (IO.userError "invalid radix or decimal")
  unless Before.parse "1970-01-01" == some (.utc 0) &&
      Before.parse "1970-01-01T01:30:00+0130" == some (.utc 0) &&
      Before.parse "1970-01-01T00:00:00" == some (.wall 0) &&
      Before.parse "1/1/1970" == some (.wall 0) && (Before.parse "1970-13-01").isNone do
    throw (IO.userError "calendar or clock source")
  let .ok args := Vnpm.CLI.Argv.parse ["--tag","--","--global","exact"] |
    throw (IO.userError "string delimiter")
  unless args.positional == ["--global","exact"] && args.options == [("tag",.flag true)] do
    throw (IO.userError "end of options consumed by a string")
  let browser := fun src => (Validation.check ctx src "browser" (.text "viewer")).toOption
  unless browser .cli == some (.flag true) && browser .env == some (.text "viewer") &&
      (Validation.check ctx .cli "browser" (.flag false)).toOption == some (.flag false) do
    throw (IO.userError "browser coercion depends on the source")
  let cli : Layer := { bindings := [("save-dev", .flag false), ("location", .text "bad")] }
  let env : Layer := { bindings := [("save-peer", .flag true), ("tag", .text "test")] }
  unless (Validation.visibleEnv cli env).bindings == [("tag", .text "test")] do
    throw (IO.userError "unexpected environment precedence")
  let (valid, warnings) := Validation.clean ctx .cli cli
  unless valid.bindings == [("save-dev", .flag false)] && warnings.length == 2 do
    throw (IO.userError "expected invalid location diagnostic")
  let .error _ := Validation.exclusions [] ["save-dev", "save-peer"] |
    throw (IO.userError "mutually exclusive flags accepted")
  let .ok () := Validation.exclusions [] ["save", "save-peer"] |
    throw (IO.userError "independent flags rejected")
  -- @npmcli/config "exclusive options conflict". A reference to a
  -- variable selects no definition, yet introduces its expanded key.
  let names := [("key","save-prod")]
  let alias := "${key}"
  let prior := ["save-dev"]
  let .ok () := Validation.namedExclusions names none prior [alias] |
    throw (IO.userError "expanded option was checked as a literal option")
  let .error err := Validation.namedExclusions names none [] [alias, "save-dev"] |
    throw (IO.userError "literal option did not see the expanded sibling")
  unless err == "--save-dev cannot be provided when using --save-prod" do
    throw (IO.userError "wrong exclusive option diagnostic")
  let .ok () := Validation.namedExclusions names (some cli) prior ["save-prod"] |
    throw (IO.userError "environment sibling was not skipped")
  let mixed := {ctx with env := names ++ [("npm_config_" ++ alias,"false"),("npm_config_save_prod","true")]}
  let visible := Validation.inputEnvironment mixed cli
  unless visible.bindings.lookup "save-prod" == some (.flag false) &&
      visible.declaredKeys == some [alias, "save-prod"] do
    throw (IO.userError "literal environment key masked an interpolated assignment")
  -- loadEnv retains the position of the first raw alias. Expansion
  -- then decides which value wins between distinct source names.
  let reordered := {ctx with env := [("option","message"),("inner","final"),("V"," ${inner} "),
    ("npm_config_${option}","a"), ("npm_config_message","${V}"), ("NPM_CONFIG_${OPTION}","b"),
    ("npm_config_ca"," ${inner}\n\n${V} ")]}
  let result := Validation.inputEnvironment reordered {}
  unless result.declaredKeys == some ["${option}","message","ca"] &&
      result.bindings.lookup "message" == some (.text " ${inner} ") &&
      (result.bindings.filter (·.1 == "ca")).map Prod.snd ==
        [.text " ${inner} ",.text "final"] do
    throw (IO.userError "environment spelling, blank lines or one-pass substitution changed")
  let plain := {ctx with env := [("npm_config_save_prod","true"),("npm_config_message","${missing?}")]}
  let withoutAlias := Validation.inputEnvironment plain cli
  unless withoutAlias.declaredKeys == some ["save-prod","message"] &&
      (withoutAlias.bindings.lookup "save-prod").isNone &&
      withoutAlias.bindings.lookup "message" == some (.text "") do
    throw (IO.userError "skipped sibling changed the list of raw names or an optional field")
  -- workspaces/config/lib/definitions/definitions.js buildOmitList.
  let cfg := (({} : Layers).set .defaults (defaults ctx)).set .cli {
    bindings := [("production", .flag true), ("include", .text "dev"),
      ("omit", .text "peer"), ("omit", .text "peer"), ("optional", .flag false)] }
  let actual := Dependencies.flatten cfg
  unless actual.values "omit" == [.text "peer", .text "optional"] &&
      actual.values "include" == [.text "dev"] do throw (IO.userError "omit precedence")
  -- workspaces/config/test/definitions/definitions.js, "flatteners that populate flat.omit array".
  let flattenFile := fun entries =>
    Dependencies.flatten ((({} : Layers).set .defaults (defaults ctx)).set .user {bindings := entries})
  -- workspaces/config/lib/definitions/definitions.js mutates only the
  -- active source. The original file must still be available for saving.
  let legacy := ("legacy-bundling", Value.flag true)
  let shallow := ("global-style", Value.flag true)
  let exact := ("save-exact", Value.flag true)
  let user : Layer := {bindings := [legacy, shallow, exact], raw := some "save-exact=true\n"}
  let cfg := (({} : Layers).set .user user).set .project
    {bindings := [("install-strategy", .text "hoisted"), ("save-prefix", .text "~")]}
  let result := Dependencies.flatten cfg
  unless result.string "install-strategy" == "hoisted" &&
      result.read .user "install-strategy" == some (.text "nested") &&
      result.read .project "save-prefix" == some (.text "") &&
      result.read .user "save-prefix" == some (.text "") &&
      (result.atSource .user).raw == user.raw && (result.atSource .project).raw.isNone &&
      (flattenFile [shallow, legacy]).string "install-strategy" == "shallow" do
    throw (IO.userError "derived scalar values crossed configuration layers")
  let extras := flattenFile [("include",.text "dev"), exact, ("otp",.text "test-only")]
  unless (extras.atSource .user).keys ==
      ["otp", "save-exact", "include", "auth-type", "save-prefix", "omit"] &&
      extras.string "auth-type" == "legacy" &&
      (flattenFile [("otp",.null)]).string "auth-type" == "web" do
    throw (IO.userError "derived option insertion order")
  -- workspaces/config/lib/definitions/definitions.js flatten functions.
  let noPrimitive := Value.record true [("x",.str "fixture")]
  let cache := ("cache", Value.sequence [])
  let age := ("min-release-age",noPrimitive)
  let before := ("before",Value.null)
  -- A higher-priority path cannot erase an earlier file read failure.
  let ca := ("cafile",Value.text "dir")
  let dirIssue := Vnpm.Runtime.CaFile.directory
  let globalFile := Vnpm.Runtime.CaFile.attach {bindings := [ca]} (some dirIssue)
  let shadowed := (({} : Layers).set .global globalFile).set .cli
    {bindings := [("cafile",.text "valid")]}
  let result := Dependencies.flatten shadowed
  unless result.flattenFailure == some dirIssue.message && result.flattenCode == "EISDIR" &&
      result.string "cafile" == "valid" && dirIssue.exitCode == 235 &&
      (Dependencies.flatten (shadowed.set .global {globalFile with bindings := [ca,cache]})).flattenCode ==
        "ERR_INVALID_ARG_TYPE" &&
      (Dependencies.flatten (shadowed.set .global {globalFile with bindings := [cache,ca]})).flattenCode ==
        "EISDIR" &&
      (Dependencies.flatten (shadowed.set .global {globalFile with bindings := [("cafile",.null)]})).flattenFailure.isNone do
    throw (IO.userError "optional config file error ordering")
  let pathIssue := flattenFile [age,cache]
  let earlier := flattenFile [cache,age]
  unless pathIssue.flattenFailure == some "The \"path\" argument must be of type string. Received an instance of Array" &&
      pathIssue.flattenCode == "ERR_INVALID_ARG_TYPE" &&
      earlier.flattenFailure == some Validation.conversionError && earlier.flattenCode.isEmpty &&
      (flattenFile [age,before]).flattenFailure.isNone && (flattenFile [before,age]).flattenFailure.isNone &&
      (flattenFile [("cafile",.flag false)]).flattenFailure.isNone &&
      (flattenFile [("cafile",.flag true)]).flattenCode == "ERR_INVALID_ARG_TYPE" &&
      (flattenFile [("searchexclude",.flag false)]).flattenFailure ==
        some "obj[key].toLowerCase is not a function" &&
      (flattenFile [("min-release-age-exclude",.null)]).flattenFailure ==
        some "Cannot read properties of null (reading 'flatMap')" do
    throw (IO.userError "configuration flattener types and first failure code")
  -- workspaces/config definitions min-release-age-exclude.flatMap.
  let excluded := "min-release-age-exclude"
  let bad : Value := .indexed [.hole,.section [("x",.bool true)]]
  let masked : Value := .array [.obj [("toString",.str "custom")]]
  let ok : Value := .indexed [.hole,.value (some (.obj [("x",.bool true)]))]
  unless (flattenFile [(excluded,bad)]).flattenFailure == some Validation.conversionError &&
      (flattenFile [(excluded,masked)]).flattenFailure == some Validation.conversionError &&
      (flattenFile [(excluded,ok)]).flattenFailure.isNone &&
      (flattenFile [(excluded,bad),cache]).flattenCode == "ERR_INVALID_ARG_TYPE" &&
      (flattenFile [cache,(excluded,bad)]).flattenFailure == some Validation.conversionError &&
      (flattenFile [(excluded,bad),before]).flattenFailure == some Validation.conversionError do
    throw (IO.userError "min-release-age-exclude array conversion and error priority")
  -- A bad template stops before any editor or command. The first
  -- triggering property controls which error wins in the same layer.
  let arrayAgent := ("user-agent",Value.array [.str "custom"])
  let badOmit := ("omit",Value.flag true)
  let invalidAgent := some "value.replace is not a function"
  let invalidOmit := some (Dependencies.iterableError "boolean true")
  for v in [Value.flag true,.flag false,.number (.fromInt 3),.record true [],
      .sequence [],.array [.str "value"],.emptyList] do
    unless (flattenFile [("user-agent", v)]).flattenFailure == invalidAgent do
      throw (IO.userError "accepted nonstring template")
  unless (flattenFile [badOmit,arrayAgent]).flattenFailure == invalidAgent &&
      (flattenFile [arrayAgent,badOmit]).flattenFailure == invalidOmit &&
      (flattenFile [arrayAgent,badOmit,("workspaces",.flag false)]).flattenFailure == invalidAgent &&
      (flattenFile [("user-agent",.text "null")]).flattenFailure.isNone &&
      (flattenFile [("user-agent",.null)]).flattenFailure ==
        some "Cannot read properties of null (reading 'replace')" do
    throw (IO.userError "configuration failure order")
  let files := (({} : Layers).set .global {bindings := [arrayAgent]}).set .user
    {bindings := [("user-agent",.text "ok")]}
  unless (Dependencies.flatten files).flattenFailure == invalidAgent do
    throw (IO.userError "a higher agent cleared a lower error")
  let aliases := flattenFile [("only", .array [.str "prod"]), ("also", .array [.str "development"]),
    ("optional", .array [.bool false]), ("dev", .flag true)]
  unless aliases.values "include" == [.text "dev"] && aliases.values "omit" == [] do
    throw (IO.userError "array alias coercion and strict optional comparison")
  let invalid := flattenFile [("production", .text "0"),("omit", .flag true)]
  unless invalid.flattenFailure == some "omit.push is not a function" do
    throw (IO.userError "truthy production should attempt push before Set")
  let filtered := flattenFile [("omit", .text "peer"),("include", .record true [])]
  unless filtered.flattenFailure == some "include.includes is not a function" do
    throw (IO.userError "includes should precede conversion of include to Set")
  let cleared := flattenFile [("omit", .flag false),("include", .array [.null])]
  unless cleared.values "omit" == [] && cleared.values "include" == [.null] &&
      cleared.render "include" == "" && cleared.flattenFailure.isNone do
    throw (IO.userError "scalar fallback vs singleton null array")
  let parent := (({} : Layers).set .defaults (defaults ctx)).set .user
    {bindings := [("omit", .array [.str "dev"]), ("include", .array [.str "peer"])]}
  let layers := Dependencies.flatten <| parent.set .project {
    bindings := [("dev", .flag true), ("also", .text "dev"), ("omit", .array [.str "optional"])]}
  unless layers.productionEnv && layers.values "omit" == [.text "optional"] &&
      layers.values "include" == [.text "peer",.text "dev"] &&
      layers.read .user "include" == some (.array [.str "peer",.str "dev",.str "dev"]) &&
      layers.read .user "omit" == parent.read .user "omit" &&
      parent.read .user "include" == some (.array [.str "peer"]) do
    throw (IO.userError "parent appends, child de-duplication and independent export snapshot")
  let includeDev := Dependencies.flatten <| (({} : Layers).set .defaults (defaults ctx)).set .cli
    {bindings := [("include", .text "dev"), ("production", .flag true)]}
  unless !includeDev.productionEnv && (includeDev.values "omit").isEmpty do
    throw (IO.userError "a filtered dev push must not enable production")
  IO.println "Configuration type, exclusion and dependency selection tests passed."

end Tests.Validation
