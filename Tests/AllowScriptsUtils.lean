import Vnpm.Runtime.ExecuteInstall
import Vnpm.Archive.Pack
import Vnpm.CLI.HelpData

namespace Tests.AllowScriptsUtils

open Vnpm Vnpm.Runtime Vnpm.Graph

private def project (base : System.FilePath) (pkg : Option String) (rc := "")
    (sub := false) (strategy := "hoisted") : IO Loaded := do
  let root := base / "project"
  for name in ["project", "home", "cache", "prefix", "npm", "tmp"] do
    IO.FS.createDir (base / name)
  if let some text := pkg then IO.FS.writeFile (root / "package.json") text
  if !rc.isEmpty then IO.FS.writeFile (root / ".npmrc") rc
  let cwd := if sub then root / "packages/sub" else root
  if sub then
    IO.FS.createDirAll cwd
    IO.FS.writeFile (cwd / "package.json") r#"{"name":"sub"}"#
  let nodeExe ← Runtime.findNode [("PATH",(← IO.getEnv "PATH").getD "")] (← IO.Process.getCurrentDir).toString
  if nodeExe == (← IO.appPath).toString then throw (IO.userError "node is required")
  let ctx : Config.Context := {
    cwd := cwd.toString, home := (base / "home").toString
    appRoot := (base / "npm").toString, nodeExe
    env := [("npm_config_prefix",(base / "prefix").toString), ("npm_config_cache",(base / "cache").toString),
      ("npm_config_userconfig",(base / "home/.npmrc").toString),
      ("npm_config_globalconfig",(base / "prefix/npmrc").toString)] }
  -- Prefix discovery itself is under test for the workspace case.
  let args := ["install", "--offline", "--no-fund", "--no-audit", "--json", "--no-color",
    "--install-strategy=" ++ strategy, "--strict-allow-scripts"] ++
    if sub then [] else ["--prefix=" ++ root.toString]
  let .ok argv := CLI.Argv.parse args | throw (IO.userError "invalid test arguments")
  let loaded ← match ← Runtime.load ctx argv with
    | .ok loaded => pure loaded
    | .error e => throw (IO.userError e.message)
  unless loaded.paths.localPrefix == root.toString && loaded.config.flag "offline" &&
      loaded.config.flag "strict-allow-scripts" && loaded.config.string "install-strategy" == strategy do
    throw (IO.userError s!"unexpected config for {cwd}, prefix {loaded.paths.localPrefix}")
  return loaded

private def policy (loaded : Loaded) : IO Lifecycle.AllowScripts.Resolution := do
  match ← Review.configure loaded with
  | .ok p => return p
  | .error e => throw (IO.userError e.stderr)

-- test/lib/utils/resolve-allow-scripts.js #13-17. Read the files and the
-- selected project prefix through the same path as a real install.
private def sources : IO Unit := do
  let check := fun (pkg : Option String) (rc : String) (sub : Bool) (source : String)
      (entries warnings : List String) => IO.FS.withTempDir fun base => do
    let loaded ← project base pkg rc sub
    let result ← policy loaded
    unless result.source == some source && result.entries == entries.map (·, Json.bool true) &&
        result.warnings == warnings &&
        Review.warnings loaded.config result == String.join (warnings.map ("npm warn install-scripts " ++ · ++ "\n")) do
      throw (IO.userError s!"unexpected policy or warning stream {repr result} {repr (Review.warnings loaded.config result)}")
  let range := fun (source key : String) =>
    s!"{source}: ignoring \"{key}\" — semver ranges (^, ~, >=, <) are not allowed; " ++
      "use exact versions joined by \"||\" instead"
  let tag := fun (key : String) =>
    s!"package.json: ignoring \"{key}\" — dist-tag specs (@latest, @next, ...) are not allowed; " ++
      "use exact versions joined by \"||\", or the bare package name, instead"
  check none "allow-scripts = canvas" false ".npmrc" ["canvas"] []
  check (some r#"{"name":"root","workspaces":["packages/*"],"allowScripts":{"sharp":true}}"#)
    "" true "package.json" ["sharp"] []
  check (some (r#"{"name":"p","allowScripts":{"sharp@^0.33.0":true,"canvas@~2.11.0":true,"# ++
    r#""core-js@>=3.0.0":true,"good@1.2.3":true,"also-good":true,"disjunction@1.0.0 || 2.0.0":true}}"#))
    "" false "package.json" ["good@1.2.3","also-good","disjunction@1.0.0 || 2.0.0"]
    (["sharp@^0.33.0","canvas@~2.11.0","core-js@>=3.0.0"].map (range "package.json"))
  check (some r#"{"name":"p","allowScripts":{"sharp@latest":true,"canvas@next":true,"good@1.2.3":true}}"#)
    "" false "package.json" ["good@1.2.3"] (["sharp@latest","canvas@next"].map tag)
  check (some r#"{"name":"p"}"#) "allow-scripts = canvas, sharp@^0.33.0, lodash@4.17.21"
    false ".npmrc" ["canvas","lodash@4.17.21"] [range ".npmrc" "sharp@^0.33.0"]

private def context (loaded : Loaded) : IO Reify.Context := do
  let some doc := CLI.commandDocs.find? (·.path == "install") |
    throw (IO.userError "missing install command")
  let ctx ← match ← Reify.prepare loaded doc [] with
    | .error e => throw (IO.userError s!"prepare install {e.stderr}")
    | .ok ctx => pure ctx
  match ← Reify.configure ctx with
  | .ok configured => return configured
  | .error e => throw (IO.userError e.stderr)

-- test/lib/utils/warn-workspace-allow-scripts.js #1, #6-8. Preserve the
-- upstream inventory order, including the node lacking a manifest name.
private def workspaces : IO Unit := IO.FS.withTempDir fun base => do
  let ctx ← context (← project base (some r#"{"name":"root"}"#))
  let root := ctx.config.graph.root
  let node := fun (name : String) (pkg : Json) =>
    {Node.create root name pkg with workspace := true}
  let check := fun (records : List Node) (expected : String) => do
    let t := Tree.connect {
      opts := ctx.config.graph, order := records.map (·.location)
      nodes := .ofList (records.map fun n => (n.location,n)), slots := {}}
    let result ← Reify.report ctx {tree := t, plan := {}, summary := {}, messages := "", checked := none}
    unless result.exitCode == 0 && result.stderr == expected do
      throw (IO.userError s!"unexpected workspace warnings {repr result.stderr}")
  let warning := fun (name path : String) =>
    "npm warn install-scripts allowScripts in workspace " ++ name ++ " (" ++ path ++
      ") is ignored. Move the field to the project root package.json.\n"
  check [] ""
  let ws := node "ws" (.obj [("name",.str "ws"),("allowScripts",.obj [])])
  check [ws] (warning "ws" ws.path)
  check [node "" ws.pkg, Node.create root "node_modules/dep" ws.pkg] ""
  let a := node "a" (.obj [("name",.str "a"),("allowScripts",.obj [("x",.bool true)])])
  let b := node "b" (.obj [("name",.str "b"),("allowScripts",.obj [("y",.bool false)])])
  let c := node "c" (.obj [("name",.str "c")])
  check [node "" (.obj [("name",.str "root")]),a,b,c] (warning "a" a.path ++ warning "b" b.path)
  let fallback := node "fallback-name" (.obj [("allowScripts",.obj [("x",.bool true)])])
  check [fallback] (warning "fallback-name" fallback.path)

private def orphanPath := "app/node_modules/abbrev/node_modules/orphan"

private def assertOrphan (tree : Tree) (linked := false) : IO Unit := do
  let some orphan := tree.node? orphanPath | throw (IO.userError "missing orphan from inventory")
  let subject := Lifecycle.ScriptIdentity.subject tree (Lifecycle.ScriptIdentity.linkIndex tree) orphan
  unless orphan.parent.isNone && (tree.flagsAt orphanPath).extraneous && subject.edges.isEmpty &&
      subject.links.length == (if linked then 1 else 0) && !subject.registry do
    throw (IO.userError s!"unexpected orphan {orphan.parent} {repr subject}")

private def rejected (name : String) (result : Option CLI.Result) : IO Unit := do
  let some failure := result | throw (IO.userError s!"strict preflight accepted {name}")
  let .ok data := Json.parse failure.stdout | throw (IO.userError failure.stderr)
  let text := "--strict-allow-scripts: 1 package(s) have install scripts not covered by allowScripts:\n" ++
    "  " ++ name ++ "@1.0.0 (install: node-gyp rebuild)\n" ++
    "Approve them with `npm install-scripts approve`, deny them with " ++
    "`npm install-scripts deny`, or bypass this check with `--dangerously-allow-all-scripts`."
  unless failure.exitCode == 1 && failure.errorCode == "ESTRICTALLOWSCRIPTS" &&
      (data.get "error").text "summary" == text do
    throw (IO.userError s!"unexpected strict preflight failure {failure.stdout}")

-- test/lib/utils/strict-allow-scripts-preflight.js #9-12. Real graph flags
-- and incoming links determine whether a detached script can be skipped.
private def preflight : IO Unit := IO.FS.withTempDir fun base => do
  let ctx ← context (← project base (some r#"{"name":"root"}"#))
  let root := ctx.config.graph.root
  let script := fun (loc name : String) =>
    let pkg := Json.obj [("name",.str name),("version",.str "1.0.0"),("hasInstallScript",.bool true),
      ("scripts",.obj [("install",.str "node-gyp rebuild")])]
    {Node.create root loc pkg with resolved := s!"https://registry.npmjs.org/{name}/-/{name}-1.0.0.tgz"}
  let make := fun (extra : List Node) (required : Bool) => do
    let deps := if required then [("required", Json.str "*")] else []
    let main := Node.create root "" (.obj [("dependencies",.obj deps)])
    let records := main :: script orphanPath "orphan" :: extra
    match (Tree.build ctx.config.graph records).bind Flags.calculate with
    | .ok t => pure t
    | .error e => throw (IO.userError e.message)
  let opts := ctx.access.options ctx.cfg
  let actual ← make [] false
  assertOrphan actual
  unless (← BuildScripts.preflight ctx.cfg actual opts).isNone do
    throw (IO.userError "fresh ideal tree must skip disconnected inventory records")
  let linked ← make [Node.create root "node_modules/alias" (.obj []) (some orphanPath)] false
  assertOrphan linked true
  let denied := {opts with entries := [("orphan",Json.bool false)]}
  rejected "orphan" (← BuildScripts.preflight ctx.cfg linked denied)
  let mixed ← make [script "node_modules/required" "required"] true
  assertOrphan mixed
  rejected "required" (← BuildScripts.preflight ctx.cfg mixed opts)
  let .ok ideal := Tree.build ctx.config.graph [] | throw (IO.userError "empty ideal inventory")
  unless (← BuildScripts.preflight ctx.cfg ideal opts).isNone do
    throw (IO.userError "unexpected empty ideal tree rejection")
  -- Rebuild calls preflight with the physical inventory and Review.options
  -- even when the separate ideal inventory would have passed.
  rejected "orphan" (← BuildScripts.preflight ctx.cfg actual (Review.options ctx.cfg ctx.access.grants))


-- test/fixtures/allow-scripts-orphan.js. Seed only the expected tarball in
-- the isolated offline cache, without supplying a package for the orphan.
private def workspaceRoot := Json.obj [
  ("name",.str "workspace-root"),("version",.str "1.0.0"),("workspaces",.arr [.str "app"])]

private def fixture (root cache : System.FilePath) : IO Unit := do
  let deps := Json.obj [("abbrev",.str "1.0.0")]
  let app := Json.obj [("name",.str "app"),("version",.str "1.0.0"),("dependencies",deps)]
  let pkg := Json.obj [("name",.str "abbrev"),("version",.str "1.0.0")]
  let index := "module.exports = \"hello world\""
  IO.FS.createDirAll (root / "app/node_modules")
  IO.FS.writeFile (root / "app/package.json") app.render
  IO.FS.writeFile (root / "app/index.js") index
  let .ok p := Archive.Pack.member pkg "package.json" 0o644 pkg.render.toUTF8 |
    throw (IO.userError "invalid package.json entry")
  let .ok i := Archive.Pack.member pkg "index.js" 0o644 index.toUTF8 |
    throw (IO.userError "invalid index.js entry")
  let .ok bytes := Archive.Writer.write #[p,i] | throw (IO.userError "invalid tarball")
  let url := "https://registry.npmjs.org/abbrev/-/abbrev-1.0.0.tgz"
  let info := Registry.ResponseCache.metadata {url}
    {url, status := 200, reason := "OK", headers := [], body := bytes} (← DiskCache.clock)
  let _ ← DiskCache.put cache (Cache.requestKey url) bytes (some info)
  let packages := Json.obj [
    ("", workspaceRoot),
    ("node_modules/abbrev", .obj [("version",.str "1.0.0"),("resolved",.str url)]),
    ("node_modules/app", .obj [("resolved",.str "app"),("link",.bool true)]),
    ("app", .obj [("version",.str "1.0.0"),("dependencies",deps)]),
    (orphanPath, .obj [("version",.str "1.0.0"),
      ("resolved",.str "https://registry.npmjs.org/orphan/-/orphan-1.0.0.tgz"),
      ("hasInstallScript",.bool true),("extraneous",.bool true)])]
  let lock := Json.obj [("name",.str "workspace-root"),("version",.str "1.0.0"),
    ("lockfileVersion",.num ⟨3,0⟩),("requires",.bool true),("packages",packages)]
  IO.FS.writeFile (root / "package-lock.json") lock.render

-- test/lib/utils/strict-allow-scripts-preflight.js #7-9. Observe the
-- actual resolver, real unpack and physical tree after each layout.
private def orphanInstall (strategy : String) (deny := true) : IO Unit := IO.FS.withTempDir fun base => do
  let pkg := if deny then workspaceRoot.set "allowScripts" (.obj [("orphan",.bool false)])
    else workspaceRoot
  let loaded ← project base (some pkg.render) (strategy := strategy)
  let root := base / "project"
  fixture root (base / "cache/_cacache")
  let ctx ← context loaded
  let events ← IO.mkRef ([] : List String)
  let builds ← IO.mkRef (0 : Nat)
  let observer : Reify.Observer := {
    start := fun name => if name == "idealTree" then builds.modify (· + 1) else pure ()
    build.launching := fun h => events.modify (h.event :: ·)
    running := fun _ event _ => events.modify (event :: ·) }
  let ctx := {ctx with observer, settings.prune := if deny then false else ctx.settings.prune}
  unless ctx.access.preflight && !ctx.cfg.flag "ignore-scripts" &&
      ctx.access.grants.entries == (if deny then [("orphan",.bool false)] else []) do
    throw (IO.userError "strict script policy missing")
  let prepared ← match ← Reify.resolve ctx with
    | .error e => throw (IO.userError s!"{strategy} preflight {e.stderr}")
    | .ok p => pure p
  assertOrphan prepared.tree
  unless (← builds.get) == 1 do throw (IO.userError "ideal tree not built exactly once")
  let result ← Reify.reify {ctx with ideal := some prepared.solution}
  if let .error e := result then throw (IO.userError s!"{strategy} reify {e.stderr}")
  unless (← builds.get) == 1 && (← events.get).isEmpty do
    throw (IO.userError "rebuilt the ideal tree or started a lifecycle hook")
  let dest := root / (if strategy == "linked" then "app/node_modules" else "node_modules") / "abbrev"
  let .ok pkg := Json.parse (← IO.FS.readFile (dest / "package.json")) |
    throw (IO.userError "invalid installed manifest")
  unless pkg.text "name" == "abbrev" && pkg.text "version" == "1.0.0" &&
      (← IO.FS.readFile (dest / "index.js")) == "module.exports = \"hello world\"" &&
      (← Transaction.kind (root / orphanPath)).isNone do
    throw (IO.userError s!"{strategy} reified the wrong packages")
  match ← loadActual ctx.config.graph ctx.config.lock (force := true) (inventory := true) with
  | .error e => throw (IO.userError e.message)
  | .ok t =>
    unless t.all.any (·.name == "abbrev") && !t.all.any (·.name == "orphan") do
      throw (IO.userError s!"unexpected actual {strategy} inventory {repr (t.all.map (·.name))}")


-- test/lib/utils/strict-allow-scripts-preflight.js #15-16. Count the
-- actual solver invocations, including on a second preflight without a
-- grant, so reuse cannot suppress validation of an already built tree.
private def buildCount (name : String) : IO Unit := IO.FS.withTempDir fun base => do
  let deps := Json.obj [(name,.str "1.0.0")]
  let root := Json.obj [("name",.str "root"),("version",.str "1.0.0"),("dependencies",deps)]
  let pkg := root.set "allowScripts" (.obj [(name,.bool true)])
  let loaded ← project base (some pkg.render)
  let location := "node_modules/" ++ name
  let dep := Json.obj [("version",.str "1.0.0"),("hasInstallScript",.bool true),
    ("resolved",.str s!"https://registry.npmjs.org/{name}/-/{name}-1.0.0.tgz")]
  let lock := Json.obj [("lockfileVersion",.num ⟨3,0⟩),("requires",.bool true),
    ("packages",.obj [("",root),(location,dep)])]
  IO.FS.writeFile (base / "project/package-lock.json") lock.render
  let ctx ← context loaded
  let counts ← IO.mkRef (0 : Nat)
  let ctx := {ctx with observer.start := fun timer =>
    if timer == "idealTree" then counts.modify (· + 1) else pure ()}
  let .ok first ← Reify.resolve ctx | throw (IO.userError s!"approved fresh preflight {name}")
  unless (← counts.get) == 1 && (first.tree.node? location).isSome do
    throw (IO.userError "fresh preflight did not build the requested tree once")
  counts.set 0
  let cached := {ctx with ideal := some first.solution}
  let .ok _ ← Reify.resolve cached | throw (IO.userError s!"approved cached preflight {name}")
  let .error err ← Reify.resolve {cached with access.grants := {}} |
    throw (IO.userError "cached preflight bypassed missing grant")
  unless (← counts.get) == 0 && err.errorCode == "ESTRICTALLOWSCRIPTS" &&
      err.stderr.contains (name ++ "@1.0.0") do
    throw (IO.userError s!"cached preflight rebuilt the tree or reported the wrong error {err.stderr}")

def run : IO Unit := do
  sources
  workspaces
  preflight
  orphanInstall "hoisted" false
  for strategy in ["hoisted", "linked"] do orphanInstall strategy
  for name in ["pre-built", "fresh-pkg"] do buildCount name
  IO.println "Allow-scripts configuration, workspace warnings and strict preflight passed."

end Tests.AllowScriptsUtils
