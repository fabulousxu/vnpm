import Vnpm.Runtime.Api
import Vnpm.Api.Broker
import Vnpm.Api.PackGitRetry

namespace Tests.Api

open Vnpm Vnpm.Api

def request (name : String) (data : Json) : IO Json := do
  let frame := Json.arr [.str "vnpm/1",.str name,data]
  let .ok (operation,payload) := decode frame.render.toUTF8 | throw (IO.userError "API decoding")
  let .ok result ← Runtime.Api.dispatch operation payload | throw (IO.userError "API dispatch")
  let some text := String.fromUTF8? (encode (.ok result)) | throw (IO.userError "API bytes")
  let .ok answer := Json.parse text | throw (IO.userError "API JSON")
  unless answer == .arr [.str "vnpm/1",.bool true,result] do throw (IO.userError "API envelope")
  return result

def values : IO Unit := do
  let url := Json.arr [.str "string",.str "https:",.bool true]
  let object := Json.arr [.str "other",.str "http:",.bool true]
  let nested := Json.arr [.str "array",.str "http:",.bool true]
  let absent := Json.arr [.str "other",.str "http:",.bool false]
  let data := fun xs => Json.arr [.bool true,.bool true,.arr xs]
  let valid := fun xs => request "fund.isValidFunding" (data xs)
  unless (← request "fund.normalizeFunding" (data [object,.null,url,nested])) ==
      .arr [.str "reuse",.str "hole",.str "wrap",.str "reuse"] &&
      (← valid []) == .bool true && (← valid [url,.null,object]) == .bool true &&
      (← valid [object,nested]) == .bool false && (← valid [absent]) == .bool false do
    throw (IO.userError "funding source plan")
  for raw in ["", "{}", "[1,2,3]", "[\"vnpm/2\",\"fund.isValidFunding\",null]"] do
    unless (decode raw.toUTF8).isOk == false do throw (IO.userError "invalid API frame")
  for arg in [Json.null, data [.arr []], data [.arr [.str "unknown",.str "https:",.bool true]]] do
    let .error err ← Runtime.Api.dispatch "fund.normalizeFunding" arg | throw (IO.userError "invalid slot")
    unless err.code == "EAPIPROTOCOL" do throw (IO.userError "invalid slot accepted")

def graphs : IO Unit := do
  let no := Json.arr [.bool false,.bool false,.arr [.arr [.str "other",.str "",.bool false]]]
  let yes := Json.arr [.bool false,.bool true,.arr [.arr [.str "string",.str "https:",.bool true]]]
  let row := fun name version funding children =>
    Json.arr [.str name,.str version,.bool true,funding,.bool true,.arr children,.arr children,.arr []]
  let tree := fun count ws rows =>
    Json.arr [.bool count,.bool true,.bool true,.arr ws,.arr rows]
  let root := row "root" "1" no [.str "1",.str "2",.str "1"]
  let a := row "a" "1" no [.str "3",.str "1"]
  let b := row "b" "1" yes [.str "1"]
  let c := row "b" "1" no []
  let ask := fun ws => request "fund.readTree" (tree true ws [root,a,b,c])
  unless (← ask []) == .arr [.num 1] && (← ask [.str "1"]) == .arr [.num 0] do
    throw (IO.userError "siblings, workspace scope or funding cycle")
  let .arr [count,source,_,deps,refs] ← request "fund.readTree" (tree false [] [root,a,b,c])
    | throw (IO.userError "missing tree result")
  unless count == .num 1 && source == .str "package" &&
      deps == .arr [.obj [("b",.str "2")],.null] && refs.items.length == 1 do
    throw (IO.userError "duplicate funding references")
  for arg in [tree false [] [], tree true [] [root], tree true [.str "4"] [root,a,b,c],
      tree false [] [.str "not a row"],tree true [] [row "p" "1" yes [.num 0]]] do
    let .error err ← Runtime.Api.dispatch "fund.readTree" arg | throw (IO.userError "malformed graph")
    unless err.code == "EAPIPROTOCOL" do throw (IO.userError "bad graph accepted")

def actual : IO Unit := do
  let fields := [("funding",Json.str "https://support.test/"),("name",.str "abc"),("version",.str "1")]
  let pkg := Json.obj ([("token",.str "private")] ++ fields ++ [("scripts",.obj [])])
  unless Runtime.ApiFunding.fields pkg == fields do throw (IO.userError "funding properties")
  for path in ["", "relative", "/bad/../path", "/dir/./file", "/dir/\x00data"] do
    let .error e ← Runtime.Api.dispatch "fund.read" (.obj [("path",.str path)]) |
      throw (IO.userError "invalid API paths")
    unless e.code == "EAPIPROTOCOL" do throw (IO.userError "wrong path error")
  let e := Runtime.ApiFunding.graphError "/dir" ⟨"","must provide string spec"⟩
  unless e.name == "TypeError" && e.code.isEmpty do throw (IO.userError "funding graph failure")

def membership : IO Unit := do
  let str := fun v => Json.arr [.str "string",.str v]
  let opts := Json.str "object"
  let plan := fun name args empty => Json.arr [.str name,.arr args,.bool empty]
  let set := plan "org.set" [str "@c/d",str "@user",opts,opts] true
  let details ← request "membership.plan" set
  unless details.text "method" == "PUT" && details.text "path" == "/-/org/c%2Fd/user" &&
      details.get "options" == .num 2 && details.get "body" ==
        .arr [.arr [.str "user",.arr [.str "literal",.str "user"]],.arr [.str "role",.arr [.str "missing"]]] do
    throw (IO.userError "org.set overload")
  let action := plan "team.rm" [.str "array",str "@x:one:two",opts] false
  let reply ← request "membership.plan" action
  unless reply.text "path" == "/-/team/x/one%3Atwo/user" && reply.text "scope" == "x" &&
      reply.text "method" == "DELETE" && reply.text "reply" == "ignore" do
    throw (IO.userError "team.rm plan")
  for (arg,code) in [(plan "org.ls" [str "@..",opts] false,"EINVALIDPATH"),
      (plan "team.add" [str "abc",str "bad",opts] false,"EINVALIDTYPE"),
      (plan "org.set" [str "x",str "u",opts,opts] false,"EINVALIDTYPE"),
      (plan "team.rm" [.str "unknown",str "x:y",opts] false,"EAPIPROTOCOL"),
      (plan "team.destroy" [] false,"EAPIPROTOCOL"), (.null,"EAPIPROTOCOL")] do
    let .error err ← Runtime.Api.dispatch "membership.plan" arg | throw (IO.userError "invalid action")
    unless err.code == code do throw (IO.userError "registry validation error")

def transport : IO Unit := do
  let base := [("registry",Json.str "https://mirror.test/base/"),("path",.str "/-/org/team/user"),
    ("fields",.arr [.str "//mirror.test/:_authToken",.str "//mirror.test/base:_auth",
      .str "//mirror.test/base/-/org/team/user2:_authToken"])]
  let send := fun extra => request "registry.plan" (.obj (base ++ extra))
  let result ← send [("offline",.bool true),("method",.str "PUT"),("cache",.bool true)]
  unless result.get "auth" == .arr [.str "//mirror.test/base:",.str "basic",.bool false] &&
      result.get "permit" == .bool false && result.text "mode" == "only-if-cached" do
    throw (IO.userError "credential prefix or offline write")
  let cached ← send [("offline",.bool true),("cache",.bool true)]
  unless cached.get "permit" == .bool true && cached.get "auth" == result.get "auth" do
    throw (IO.userError "offline read")
  let other ← send [("spec",.str "@w/a"),("registries",.obj [("@w:registry",.str "https://b.test/")])]
  unless other.text "url" == "https://b.test/-/org/team/user" && other.get "auth" == .null do
    throw (IO.userError "credential crossed scope")
  for name in ["../", "%2e./", "%2E%2e/"] do
    let raw := (Json.obj base).set "path" (.str ("/" ++ name ++ "elsewhere"))
    let .error e ← Runtime.Api.dispatch "registry.plan" raw | throw (IO.userError "traversal")
    unless e.code == "ERR_INVALID_URL" do throw (IO.userError "wrong registry path error")

def http : IO Unit := do
  let origin := "https://reg.test/team/"
  let input := Json.obj [("registry",.str origin),("path",.str "/org"),("fields",.arr [
    .str "//reg.test/team/:_authToken",.str "//reg.test/team/secret/:_authToken"])]
  let msg := Json.obj [("status",.str "302"),("method",.str "POST"),("url",.str (origin ++ "org")),
    ("location",.str "another"),("input",input),("hops",.str "19")]
  unless (← request "registry.redirect" msg) == .arr [.str (origin ++ "another"),.str "GET"] do
    throw (IO.userError "registry redirect result")
  let blocked := fun (path : String) => (msg.set "location" (.str path),"EUNSAFEREDIRECT")
  for (data,code) in [blocked "../org",blocked "secret/member",blocked "//reg.test:8443/team/org",
      (msg.set "location" .null,"EINVALIDREDIRECT"),(msg.set "hops" (.str "20"),"EMAXREDIRECT"),
      (msg.set "url" (.str "invalid"),"ERR_INVALID_URL"), (.null,"EAPIPROTOCOL")] do
    let .error e ← Runtime.Api.dispatch "registry.redirect" data | throw (IO.userError "redirect")
    unless e.code == code do throw (IO.userError "wrong redirect error")
  let ask := msg.set "status" (.str "401")
  let problem ← request "registry.failure" (ask.set "challenge" (.str "basic,Otp, IPAddress"))
  unless problem == .arr [.str "HttpErrorAuthIPAddress",.str "EAUTHIP",
      .str "Login is not allowed from your IP address",.str "org",.bool false] do
    throw (IO.userError "login challenge precedence")
  let challenge ← request "registry.failure" (ask.set "hint" (.bool true))
  unless challenge == .arr [.str "HttpErrorAuthOTP",.str "EOTP",.str "OTP required for authentication",
      .str "org",.bool true] do throw (IO.userError "OTP in response body")
  for name in ["registry.report","registry.failure","registry.redirect"] do
    let .error e ← Runtime.Api.dispatch name (.obj []) | throw (IO.userError "invalid status")
    unless e.code == "EAPIPROTOCOL" do throw (IO.userError "invalid HTTP message")

def streams : IO Unit := do
  for (name,action) in [("items","item"),("pairs","pair")] do
    let row := Json.arr [.str "skip",.str action,.str "skip",.str "skip"]
    unless (← request "registry.stream" (.str name)) == .arr [.null,row,row] do
      throw (IO.userError "membership stream table")
  for (name,action) in [("package","package"),("detailed","detailed")] do
    let metadata := Json.arr [.str "skip",.str "metadata",.str "metadata",.str "metadata"]
    let entries := Json.arr [.str "skip",.str "skip",.str action,.str "flush"]
    unless (← request "registry.stream" (.str name)) == .arr [.str "objects",metadata,entries] do
      throw (IO.userError "search stream table")
  for wrong in [Json.str "json",.str "ignore",.null,.bool false,.obj []] do
    let .error e ← Runtime.Api.dispatch "registry.stream" wrong | throw (IO.userError "stream method")
    unless e.code == "EAPIPROTOCOL" do throw (IO.userError "invalid stream name")

def access : IO Unit := do
  let ask := fun xs => request "access.plan" (.arr xs)
  let .arr [q,.arr [.str "E404",fallback]] ← ask [.str "getPackages",.str "@a:b:c"] |
    throw (IO.userError "access fallback")
  unless q.text "path" == "/-/team/a/b/package" && fallback.text "path" == "/-/user/a/package" do
    throw (IO.userError "team package list")
  let .arr [grant,.null] ← ask [.str "setPermissions",.str "@org name:t",.str "@a/p@1"] |
    throw (IO.userError "grant reply")
  unless grant.text "spec" == "@a/p@1" && grant.text "method" == "PUT" &&
      grant.text "scope" == "org%20name" && grant.get "body" ==
        .arr [.arr [.str "package",.arr [.str "literal",.str "@a/p"]],
          .arr [.str "permissions",.arr [.str "argument",.num 2]]] do
    throw (IO.userError "team permission request")
  let .arr [mfa,.null] ← ask [.str "setMfa",.arr [.str "@a/pkg",.str "1"],.str "automation"] |
    throw (IO.userError "mfa result")
  unless mfa.text "path" == "/-/package/@a%2fpkg/access" && mfa.text "method" == "POST" &&
      mfa.get "body" == .arr [.arr [.str "publish_requires_tfa",.arr [.str "literal",.bool true]],
        .arr [.str "automation_token_overrides_tfa",.arr [.str "literal",.bool true]]] do
    throw (IO.userError "direct package MFA")
  for (arg,code) in [(Json.arr [.str "getPackages",.str "a:.."],"EINVALIDPATH"),
      (.arr [.str "setAccess",.str "npm:p"],"EINVALIDPACKAGENAME"),
      (.arr [.str "setMfa",.null,.null],""),
      (.arr [.str "getVisibility",.str "a@@"] ,"EINVALIDTAGNAME"),
      (.arr [.str "setPermissions",.str "bad",.str "p"],""),
      (.arr [.str "getPackages",.num 1],"EAPIPROTOCOL"), (.null,"EAPIPROTOCOL")] do
    let .error e ← Runtime.Api.dispatch "access.plan" arg | throw (IO.userError "invalid permission")
    unless e.code == code do throw (IO.userError "unexpected access error")

def search : IO Unit := do
  let ask := fun keys sort => request "search.plan" (.arr [.arr keys,.str sort,.bool true])
  let quality ← ask [.str "quality",.str "limit"] "quality"
  let manual ← ask [.str "quality",.str "limit"] "custom"
  let weighted := (quality.get "query").items
  let options := (manual.get "query").items
  unless quality.text "reply" == "detailed" && quality.text "path" == "/-/v1/search" &&
      weighted.length == 6 && weighted[1]? == some (.arr [.str "size",.arr [.str "option",.str "limit"]]) &&
      weighted[3]? == some (.arr [.str "quality",.arr [.str "literal",.num 1]]) &&
      options[3]? == some (.arr [.str "quality",.arr [.str "option",.str "quality"]]) &&
      options[4]? == some (.arr [.str "popularity",.arr [.str "literal",.num ⟨98,2⟩]]) do
    throw (IO.userError "search filter slots")
  for data in [Json.null,.arr [.arr [.num 3],.str "",.bool true],.arr [.arr [],.str "q",.null]] do
    let .error err ← Runtime.Api.dispatch "search.plan" data | throw (IO.userError "invalid search plan")
    unless err.code == "EAPIPROTOCOL" do throw (IO.userError "unexpected search error")

def version : IO Unit := do
  let select := fun value req id tag => request "version.plan"
    (.arr [value,req,id,.bool false,.bool false,tag])
  let major ← select .null (.str "major") (.str "") .null
  let same ← select (.str "v1.2.3") (.str "=1.2.3+build") (.str "") .null
  let fromGit ← select (.str "broken") (.str "from-git") .null (.str "1.3.4-beta.1")
  let beta ← select (.str "1.2.3") (.str "pre") (.str "beta") .null
  unless major.text "next" == "1.0.0" && (major.get "env").text "npm_old_version" == "0.0.0" &&
      same == .obj [("same",.str "1.2.3")] && fromGit.text "next" == "1.3.4-beta.1" &&
      (fromGit.get "env").text "npm_old_version" == "broken" && beta.text "next" == "1.2.3-beta.0" &&
      beta.get "steps" == .arr [.str "preversion",.str "save",.str "version",.str "git",.str "postversion"] &&
      (← select (.str "broken") (.str "patch") (.str "") .null) == .null &&
      (← select (.str "1.2.3") (.str "pre") .null .null) == .null do
    throw (IO.userError "version decision")
  let switches := [Json.bool true,.bool true,.str "Bump %s / %s"]
  unless (← request "version.coerce" (.str "branch-3.2.1-rc.3")) == .str "3.2.1-rc.3" &&
      (← request "version.steps" (.arr [.bool true,.bool false])) ==
        .arr [.str "package.json",.str "commit",.str "tag"] &&
      (← request "version.command" (.arr ([.str "commit",.str "1",.bool false] ++ switches))) ==
        .arr [.str "commit",.str "-n",.str "--allow-empty",.str "-S",.str "-m",.str "Bump 1 / 1"] &&
      (← request "version.command" (.arr ([.str "tag",.str "1",.str "v"] ++ switches))) ==
        .arr [.str "tag",.str "-sfm",.str "Bump 1 / 1",.str "v1"] do
    throw (IO.userError "version git commands")
  for (method,data) in [("plan",Json.null),("permission",.arr [.str "dirty",.bool false]),
      ("plan",.arr [.bool true,.null,.null,.bool false,.bool false,.null]),
      ("plan",.arr [.null,.bool false,.null,.bool false,.bool false,.null]),
      ("permission",.arr [.str "unknown",.bool true]),("steps",.null),("command",.arr []),
      ("coerce",.str "no tag"),("coerce",.bool false)] do
    let .error _ ← Runtime.Api.dispatch ("version." ++ method) data |
      throw (IO.userError s!"invalid version argument for {method}")

def documents : IO Unit := do
  let read := fun raw => request "document.read" (.arr [.str raw,.bool true])
  unless (← read "{}") == .arr [.str "\n",.str "  "] &&
      (← read "{\r\n\n  \t\n  }") == .arr [.str "\r\n\n",.str "  \t\n  "] &&
      (← read "\uFEFF[\n            3]") == .arr [.str "\n",.str "            "] &&
      (← read "{}\r") == .arr [.str "",.str ""] &&
      (← read "{\n\r  }") == .arr [.str "\n",.str "\r  "] do
    throw (IO.userError "format symbols")
  let raw := Json.str "{\n \"a\": 1\n}"
  let newWrite ← request "document.write" (.arr [.null,.bool false,.bool false,.bool false,.str "\r\n",raw])
  unless newWrite == .arr [.bool true,.str "{\r\n \"a\": 1\r\n}\r\n"] do
    throw (IO.userError "format document")
  let regular := Json.arr [.bool true,.bool true]
  for (info,same,content,code) in [(Json.null,false,false,"ESTALE"),
      (.arr [.bool false,.bool true],true,true,"EUNSAFEFILE"),
      (.arr [.bool true,.bool false],true,true,"EUNSAFEFILE"),
      (regular,false,true,"ESTALE"),(regular,true,false,"ESTALE"),(.num 7,true,true,"EAPIPROTOCOL")] do
    let .error e ← Runtime.Api.dispatch "document.write"
        (.arr [info,.bool true,.bool same,.bool content,.str "\n",raw]) |
      throw (IO.userError "unexpected file write")
    unless e.code == code do throw (IO.userError "wrong file write error")

def hooks : IO Unit := do
  let pkg := Json.obj [("name",.str "p"),("secret",.str "no"),("config",.obj [("k",.bool false)])]
  let requestBody := fun dirs => Json.arr [.str "/sdk",.str "/home/a",.arr dirs,
    .obj [("PATH",.str "/x:/z"),("Path",.str "/x:/y"),("SECRET",.str "no")],
    .str "preversion",.str "echo hi",pkg]
  let env ← request "hook.env" (requestBody [.str "a/b",.str "a",.str "."])
  let path := "/home/a/a/b/node_modules/.bin:/home/a/a/node_modules/.bin:/home/a/node_modules/.bin:" ++
    "/sdk/node_modules/@npmcli/run-script/lib/node-gyp-bin:/x:/z:/y"
  unless env.text "Path" == path && env.text "PATH" == path && (env.get? "SECRET").isNone &&
      (env.get? "npm_package_secret").isNone && env.get "npm_package_config_k" == .str "" &&
      env.text "npm_package_json" == "/home/a/a/b/package.json" &&
      env.text "npm_config_node_gyp" == "/sdk/node_modules/node-gyp/bin/node-gyp.js" do
    throw (IO.userError "direct script environment")
  for dirs in [[],[.str ""],[.str "/p",.num 0]] do
    let .error _ ← Runtime.Api.dispatch "hook.env" (requestBody dirs) |
      throw (IO.userError "empty script path")
  let status ← request "version.inspect" (.str "status")
  unless (← request "version.inspect" status) ==
      .arr [.str "--no-replace-objects",.str "status",.str "--porcelain=v1",.str "-uno"] do
    throw (IO.userError "git version probes")

def binary : IO Unit := do
  for n in [0,1,255,256,65535,65536,16777215,16777216,4294967295] do
    let dims : Wire.Sizes := ⟨n,4294967295 - n⟩
    let .ok parsed := Wire.parse (Wire.header dims) | throw (IO.userError "header length")
    unless parsed == dims do throw (IO.userError "big endian lengths")
  let raw := (Json.arr [.str "vnpm/1",.str "archive.verify",.null]).render.toUTF8
  let data := ByteArray.mk #[0,13,10,255,0]
  for (s,tailBytes) in [(Wire.Sizes.mk raw.size 4,ByteArray.empty), (⟨raw.size,6⟩,.empty),
      (⟨raw.size,5⟩,data),(⟨raw.size + 1,5⟩,.empty)] do
    let .error e := Wire.check s raw data tailBytes | throw (IO.userError "truncated or extra binary data")
    unless e.code == "EAPIPROTOCOL" do throw (IO.userError "invalid framing error")
  let .ok p ← Runtime.ApiWire.dispatch "archive.verify" .null data | throw (IO.userError "binary digest")
  let .ok checked ← Runtime.ApiWire.dispatch "archive.verify" p.metadata data |
    throw (IO.userError "digest match")
  unless checked.body == data && p.metadata == checked.metadata do throw (IO.userError "binary response")
  for (method,field) in [("archive.verify",Json.str "sha256-invalid"),
      ("archive.verify",.str "not-a-hash"),("archive.verify",.num 7),
      ("archive.manifest",.null),("archive.manifest",.bool true),("unknown",.null)] do
    let .error e ← Runtime.ApiWire.dispatch method field data | throw (IO.userError "invalid archive")
    unless (Wire.outgoing Runtime.Archive.limit (.error e)).body.isEmpty do
      throw (IO.userError "error payload")

def packing : IO Unit := do
  let source := fun value ignore write => Json.arr [.str "/root/p",.str "/home",.str value,
    .obj [("directory",.str "none"),("remote",.str "none")],.bool ignore,.bool write]
  let here ← request "pack.plan" (source "file:." false true)
  let file ← request "pack.plan" (source "../a.tgz" false true)
  let noScripts ← request "pack.plan" (source "." true false)
  unless here.text "fetch" == "/root/p" && here.get "hooks" == .bool true &&
      file.get "hooks" == .bool false && file.text "fetch" == "/root/a.tgz" &&
      noScripts.get "hooks" == .bool false && noScripts.get "write" == .bool false do
    throw (IO.userError "library pack source")
  let .error blocked ← Runtime.Api.dispatch "pack.plan" (source "https://example.test/a" false false)
    | throw (IO.userError "remote allowed")
  unless blocked.code == "EALLOWREMOTE" do throw (IO.userError "source policy")
  let .ok target := Api.Pack.destination (.obj [("name",.str "@x/y/z")]) |
    throw (IO.userError "filename")
  unless target.text == "x-y-z-undefined.tgz" do throw (IO.userError "pack separators")
  for args in [Json.null,.arr [.str "relative",.obj [],.bool true],.arr [.str "/a",.null,.bool false]] do
    let .error _ ← Runtime.Api.dispatch "pack.manifest" args | throw (IO.userError "manifest shape")
  let fields := Json.arr [.str "/none",.obj [],.str "/none",.arr [],.str ""]
  let .error e ← Runtime.ApiWire.dispatch "pack.tar" fields "x".toUTF8 |
    throw (IO.userError "pack accepted nonempty input")
  unless e.code == invalid.code do throw (IO.userError "pack protocol")

def storage : IO Unit := do
  let pkg := Json.obj [("name",.str "@q/a\\b/c"),("version",.str "1.0.0")]
  let .ok (.file dir file) := PackStore.file "/dest" pkg (.bool false) |
    throw (IO.userError "explicit pack write")
  unless dir == "/dest" && file.text == "q-a-b-c-1.0.0.tgz" do throw (IO.userError "pack path")
  let .ok (.cache path key) := PackStore.cache "/cache" "file:/foo" |
    throw (IO.userError "pack cache")
  unless path == "/cache" && key == "pacote:tarball:file:/foo" do throw (IO.userError "pack cache key")
  for dry in [Json.null,.str "false",.num 0,.bool true,.arr []] do
    let .error _ := PackStore.file "/dest" pkg dry | throw (IO.userError "implicit pack write")
  for path in ["relative","/root/..","/","/cache/./dir","/x\x00"] do
    let .error _ := PackStore.cache path "tarball" | throw (IO.userError "unsafe cache location")
  let data := "hello".toUTF8
  let hash ← Runtime.measure .sha512 data
  let task := PackStore.Target.cache "/cache" key
  let .error e := PackStore.commit task "sha512-wrong" data hash | throw (IO.userError "written unchecked")
  unless e.code == "EINTEGRITY" do throw (IO.userError "pack digest error")
  let .ok job := PackStore.commit task hash.render data hash | throw (IO.userError "pack digest refused")
  unless job.payload.data == data do throw (IO.userError "pack digest payload")

def packOrder : IO Unit := do
  let ask := fun dir enabled remember write =>
    request "pack.steps" (.arr (([dir,enabled,remember,write] : List Bool).map Json.bool))
  unless (← ask true true true true).items.map (·.string?.getD "") ==
      ["prepack","refresh","prepare","archive","cache","write","postpack"] &&
      (← ask true false false false) == .arr [.str "refresh",.str "archive"] &&
      (← ask false true false true) == .arr [.str "archive",.str "write"] do
    throw (IO.userError "pack action ordering")
  unless (← request "pack.phases" (.arr [.bool true,.bool true,.bool true,.bool true])) ==
      .arr [.arr [.str "prepack"], .arr [.str "refresh",.str "prepare",.str "archive"],
        .arr [.str "cache",.str "write",.str "postpack"]] do
    throw (IO.userError "pack retry limits")
  unless (← request "pack.retry" (.arr [.str "ENOENT",.bool false])) == .arr [.bool true,.bool true] &&
      (← request "pack.retry" (.arr [.str "EJSONPARSE",.bool false])) == .arr [.bool false,.bool false] &&
      (← request "pack.retry" (.arr [.str "EINTEGRITY",.bool true])) == .arr [.bool true,.bool false] do
    throw (IO.userError "pack retry policy")
  for data in [Json.null,.arr [.bool true],.arr [.bool true,.bool true,.bool false,.num 0]] do
    let .error _ ← Runtime.Api.dispatch "pack.steps" data | throw (IO.userError "invalid pack schedule")

def packDigest : IO Unit := do
  let bytes := "archive".toUTF8
  let sha1 ← Runtime.measure .sha1 bytes
  let sha512 ← Runtime.measure .sha512 bytes
  let invoke := fun claim size => Runtime.ApiWire.dispatch "pack.verify"
    (.arr [Json.str claim,.arr [.str "sha512"],size]) bytes
  let .ok p ← invoke sha1.render (.str "7") | throw (IO.userError "claim not verified")
  unless p.metadata == .str (sha1.render ++ " " ++ sha512.render) && p.body == bytes do
    throw (IO.userError "missing supplemental hash")
  for (claim,size,code) in [(sha1.render,Json.str "6","EBADSIZE"),
      (sha1.render ++ " sha512-notthis",.null,"EINTEGRITY"),("x-z",.null,"EINTEGRITY")] do
    let .error e ← invoke claim size | throw (IO.userError "bad pack data accepted")
    unless e.code == code do throw (IO.userError "wrong pack failure")
  for x in [Json.null,.arr [.null,.arr [.str "unknown"],.null],
      .arr [.bool true,.arr [],.null],.arr [.null,.arr [],.num 5]] do
    let .error _ ← Runtime.ApiWire.dispatch "pack.verify" x bytes | throw (IO.userError "pack digest frame")

def packFetch : IO Unit := do
  let data := fun path policy registry => Json.arr [.str path,
    .obj [("file",.str policy),("remote",.str policy)],.bool registry]
  let a ← request "pack.follow" (data "/a.tgz" "all" false)
  let b ← request "pack.follow" (data "https://host/b.tgz" "none" true)
  unless a.text "from" == "file:/a.tgz" && a.get "hooks" == .bool false &&
      b.text "type" == "remote" do throw (IO.userError "resolved archive")
  for (args,code) in [
    (data "/a.tgz" "root" false,"EALLOWFILE"),(data "/a.tgz" "all" true,"EPACKUNSAFE"),
    (data "file:./a.tgz" "all" false,"EPACKUNSAFE"),(data "/pkg" "all" false,"EPACKUNSAFE"),
    (data "https://host/b.tgz" "root" false,"EALLOWREMOTE"),(.null,"EAPIPROTOCOL")] do
    let .error e ← Runtime.Api.dispatch "pack.follow" args | throw (IO.userError "resolved source accepted")
    unless e.code == code do throw (IO.userError "resolved policy")
  unless (← request "pack.lookup" (.arr [.bool true,.str "sha512-h"])) ==
      .arr [.bool false,.str "sha512-h"] &&
    (← request "pack.miss" (.str "EIO")) == .arr [.bool false,.bool false] do
    throw (IO.userError "cache lookup")
  let first : Integrity.Hash := ⟨.sha1,"a",""⟩
  let strong : Integrity.Hash := ⟨.sha512,"b",""⟩
  let actual := [first,strong]
  let .ok task := PackFetch.record "sha512-b?opt" "test".toUTF8 actual |
    throw (IO.userError "cache measurement")
  unless task.primary == first && task.payload.measured == strong && task.index == "sha1-a sha512-b" do
    throw (IO.userError "cache metadata")
  for hashes in [[],[first],actual] do
    let .error _ := PackFetch.record "sha1-a sha512-x" "test".toUTF8 hashes |
      throw (IO.userError "unverified cache write")

def packRemote : IO Unit := do
  let site := "https://registry.example:8443/r/"
  let key := "//registry.example:8443/r/:"
  let hints := Json.obj [("method",.str "DELETE"),("force",.bool true),
    ("fields",.arr [.str (key ++ "_authToken"),.str "_authToken"]),
    ("offline",.bool true),("cache",.bool false)]
  let route := fun raw => request "pack.route" (.arr [.str site,.str raw,hints])
  let .arr [.bool true,_,allowed] ← route (site ++ "p.tgz?x=1") | throw (IO.userError "remote route")
  unless allowed.text "method" == "GET" && allowed.get "permit" == .bool false &&
      allowed.get "auth" == .arr [.str key,.str "bearer",.bool false] do
    throw (IO.userError "absolute download")
  for url in ["https://registry.example/r/a","https://registry.example:8443/other/a",
    "http://registry.example:8443/r/a",site ++ "%2e%2e/a"] do
    let .arr [.bool false,input,p] ← route url | throw (IO.userError "crossed scope")
    unless input.get "fields" == .arr [] && p.get "auth" == .null && p.get "permit" == .bool false do
      throw (IO.userError "foreign authority")
  for path in ["file:/etc/test", "http://user:pass@example.test/a", "http://h:99999/", "/relative"] do
    let .error e ← Runtime.Api.dispatch "pack.route" (.arr [.str site,.str path,hints]) |
      throw (IO.userError "unsafe transport")
    unless e.code == "ERR_INVALID_URL" do throw (IO.userError "unsafe URL error")
  let url := "https://registry.npmjs.org/a/-/pkg.tgz?x=1"
  let data := fun claim alg => Json.arr [.str url,.str "p",.str site,.str "npmjs",.str "",claim,.str alg]
  let info ← request "pack.remote" (data (.str "sha1-hash") "sha512")
  unless info.text "resolved" == "https://registry.example:8443/a/-/pkg.tgz" &&
      info.text "algorithm" == "sha1" && info.text "spec" == "p@" ++ url &&
      (info.get "headers").text "pacote-integrity" == "sha1-hash" do
    throw (IO.userError "mirror archive request")
  for raw in [data (.str "abc") "sha1", data .null "unsupported", .null] do
    let .error _ ← Runtime.Api.dispatch "pack.remote" raw | throw (IO.userError "invalid remote plan")

def packReceipt : IO Unit := do
  let bytes := "file".toUTF8
  let first ← Runtime.measure .sha512 bytes
  let .ok out := PackReceipt.inspect (.ok (.obj [])) first |
    throw (IO.userError "archive receipt")
  unless out.metadata == .arr [.obj [],.str first.digest] && out.body.isEmpty do
    throw (IO.userError "unexpected receipt")
  let .ok data ← Runtime.ApiWire.dispatch "pack.release" (.str first.digest) bytes |
    throw (IO.userError "archive changed")
  unless data.body == bytes && data.metadata == .str first.render do throw (IO.userError "release")
  for (method,arg,code) in [("pack.inspect",Json.null,"TAR_BAD_ARCHIVE"),
      ("pack.inspect",.str "other","EAPIPROTOCOL"),("pack.release",.null,"EAPIPROTOCOL"),
      ("pack.release",.str "","EAPIPROTOCOL"),("pack.release",.str first.digest,"EINTEGRITY")] do
    let .error e ← Runtime.ApiWire.dispatch method arg "other".toUTF8 |
      throw (IO.userError "invalid archive receipt")
    unless e.code == code && (Wire.outgoing 256 (.error e)).body.isEmpty do
      throw (IO.userError "rejected receipt leaked data")

def packument : IO Unit := do
  let base := "https://registry.example/path///"
  let sites := Json.obj [("@s:registry",.str base)]
  let input := Json.obj [("registry",.str "https://unused.test"),("registries",sites),
    ("method",.str "POST"),("path",.str "file:./payload"),("offline",.bool true)]
  let args := fun name version hints before full signing =>
    Json.arr [.str name,.str version,hints,.bool before,.bool full,.bool signing]
  let url := "https://registry.example/path/@s%2fname"
  for before in [true,false] do
    for full in [true,false] do
      for signing in [true,false] do
        let doc ← request "pack.document" (args "@s/name" "^1" input before full signing)
        let reportDoc ← request "arb.reportDocument" (args "@s/name" "^1" input before full signing)
        unless doc == reportDoc do throw (IO.userError "inconsistent report document")
        let key := (if before || full then "full:" else "corgi:") ++ url
        let result := doc.get "plan"
        let compact := !(before || full || signing)
        let accept := (doc.get "headers").text "accept"
        unless result.text "url" == url && doc.text "key" == key && doc.text "spec" == "@s/name@^1" &&
            result.text "method" == "GET" && result.get "permit" == .bool false &&
            ((doc.get "fallback" != .null) == compact) &&
            accept == (if compact then Registry.Metadata.installDoc else "application/json") do
          throw (IO.userError "metadata format or destination")
  for (name,spec) in [("","*"), ("bad/name","*"), ("a","file:path"), ("p","npm:q"),
      ("../a","*"), ("a","latest\x00")] do
    let .error _ ← Runtime.Api.dispatch "pack.document" (args name spec input false false false) |
      throw (IO.userError "invalid name or source")
    let .error _ ← Runtime.Api.dispatch "arb.reportDocument" (args name spec input false false false) |
      throw (IO.userError "invalid report document source")
  let .error _ ← Runtime.Api.dispatch "pack.document" .null | throw (IO.userError "metadata envelope")

def packPick : IO Unit := do
  let choose := fun doc wanted opts => request "pack.pick" (.arr [doc,.str wanted,.obj opts])
  let info := Json.obj [("name",.str "p"),("version",.str "1.0.0"),("bin",.str "./tools/a")]
  let versions := Json.obj [("1.0.0",info)]
  let table := Json.obj [("versions",versions)]
  let .arr [.bool true,.arr [.bool false,.str "versions",.str "1.0.0",bin],pkg] ←
      choose table "^1" [] | throw (IO.userError "selected object")
  unless bin == .obj [("p",.str "tools/a")] && pkg.get "bin" == bin do
    throw (IO.userError "picked bin")
  let .arr [.bool true,.arr [.bool true,.str "versions",.str "1.0.0",_],clone] ←
      choose table "*" [("avoid",.str "^1")] | throw (IO.userError "copied object")
  unless clone.get "_shouldAvoid" == .bool true do throw (IO.userError "avoid flag")
  for wanted in ["","*","^1"] do
    let .arr [.bool false,.null,problem] ← choose (.obj []) wanted [] |
      throw (IO.userError "no versions")
    unless problem.text "variant" == "empty" && problem.text "wanted" == wanted do
      throw (IO.userError "lost requested range")
  let policy := Json.obj [("policyRestrictions",table)]
  let .arr [.bool false,.arr [.bool false,.str "policyRestrictions",.str "1.0.0",edited],why] ←
      choose policy "1.0.0" [] | throw (IO.userError "policy denial")
  unless edited == bin && why.text "code" == "E403" &&
      why.get "versions" == .arr [] do throw (IO.userError "policy edit")

def claims : IO Unit := do
  let data := "original".toUTF8
  let other := "alternative".toUTF8
  let a ← Runtime.measure .sha1 data
  let b ← Runtime.measure .sha512 data
  let alt ← Runtime.measure .sha512 other
  let args := fun caller sri strict => Json.arr [caller,.obj [("integrity",.str sri)],.bool strict]
  let pair := args (.str a.render) b.render true
  unless (← request "pack.merge" pair) == .str (a.render ++ " " ++ b.render) do
    throw (IO.userError "registry digest merge")
  let both := args (.str (b.render ++ " " ++ alt.render)) b.render true
  for input in [pair,both] do
    let .ok packet ← Runtime.ApiWire.dispatch "pack.seal" input data | throw (IO.userError "seal")
    unless packet.metadata == .str b.render && packet.body == data do throw (IO.userError "sealed payload")
    let .error e ← Runtime.ApiWire.dispatch "pack.seal" input other | throw (IO.userError "unchecked alternative")
    unless e.code == "EINTEGRITY" do throw (IO.userError "alternative error")
  let one := args .null (b.render ++ " " ++ alt.render) true
  let .ok answer ← Runtime.ApiWire.dispatch "pack.seal" one other |
    throw (IO.userError "valid alternate digest")
  unless answer.metadata == .str alt.render && answer.body == other do throw (IO.userError "alternate bytes")
  for payload in [args (.str alt.render) b.render false,args .null "unknown-abc" false,
      args .null "notSRI" true,args .null (b.render ++ " bad-abc") false] do
    let .error e ← Runtime.Api.dispatch "pack.merge" payload | throw (IO.userError "invalid digest merge")
    unless e.code == "EINTEGRITY" do throw (IO.userError "merge failure")
  unless (← request "pack.merge" (args .null "notSRI" false)) == .null do
    throw (IO.userError "invented integrity field")

def registryPack : IO Unit := do
  let url := "https://registry.test/r/archive"
  let dist := Json.obj [("tarball",.str url)]
  let pkg := Json.obj [("name",.str "p"),("version",.str "1.0.0"),("dist",dist),
    ("_resolved",.str "file:/unsafe"),("dependencies",.obj [("x",.str "*")]),
    ("optionalDependencies",.obj [("x",.str "^1")]),("funding",.str "https://example.test/")]
  let args := fun name value (keys : List String) => Json.arr [.str name,.str "^1",.null,value,.arr (keys.map Json.str)]
  let found := ["1.0.0"]
  let .arr [.str origin,.arr ops] ← request "pack.registry" (args "p" pkg found) |
    throw (IO.userError "registry package")
  unless origin == url && ops.contains (.arr [.str "drop",.str "dependencies",.str "x"]) &&
      ops.contains (.arr [.str "erase",.str "dependencies"]) &&
      ops.contains (.arr [.str "set",.str "_resolved",.str url]) do
    throw (IO.userError "registry changes")
  for payload in [args "p" pkg [],args "x" pkg found,args "p" (pkg.set "_id" (.str "q@1.0.0")) found,
      args "p" pkg (found ++ ["1.2.0"])] do
    let .error e ← Runtime.Api.dispatch "pack.registry" payload | throw (IO.userError "metadata conflict")
    unless e.code == "EMANIFESTMISMATCH" do throw (IO.userError "manifest mismatch code")
  for value in [Json.null,.obj [],.obj [("tarball",.str "/archive")],
      .obj [("tarball",.str "file:/unsafe")],.obj [("tarball",.str "https://u:p@registry.test/r")]] do
    let .error _ ← Runtime.Api.dispatch "pack.registry" (args "p" (pkg.set "dist" value) found) |
      throw (IO.userError "invalid dist field")

def packTrust : IO Unit := do
  let url := "https://registry.test/x"
  let measured ← Runtime.measure .sha512 "payload".toUTF8
  let claim := Json.arr [.null,.obj [("integrity",.str measured.render)],.bool true]
  let sig := Json.obj [("keyid",.str "fixture"),("sig",.str "untrusted")]
  let input := fun facts => Json.arr [.str "p",.str "1.0.0",.str url,.null,facts,.arr [sig],.arr []]
  let .ok plan := PackTrust.read (input claim) | throw (IO.userError "registry signature plan")
  let m := plan.metadata
  unless m.info.id == "p@1.0.0" && m.integrity == some measured.render &&
      m.published == Audit.Signatures.missingTime do throw (IO.userError "signed inputs")
  let .error bad := PackTrust.reply m (Audit.Signatures.assess m plan.ring []) |
    throw (IO.userError "missing signing key")
  unless bad.code == "EMISSINGSIGNATUREKEY" do throw (IO.userError "signature failure")
  for value in [input (.arr [.null,.obj [],.bool true]),input .null,
      input (.arr [.null,.obj [("integrity",.str "sha512-xyz")],.bool true]),.null] do
    let .error _ := PackTrust.read value | throw (IO.userError "invalid registry signature request")

def packAttest : IO Unit := do
  let uri := "https://registry.test/r/"
  let path := "-/npm/v1/attestations/p@1.0.0"
  let source := "https://foreign.test/r/" ++ path ++ "?other=arg#ignored"
  let measured ← Runtime.measure .sha512 "payload".toUTF8
  let claim := Json.arr [.null,.obj [("integrity",.str measured.render)],.bool true]
  let data := fun evidence address => Json.arr [.str "p",.str "1.0.0",.str (uri ++ "p.tgz"),
    .str "1.0.0",evidence,.obj [("url",.str address)]]
  let input := fun subject => Json.arr [subject,.str uri,.bool true,.obj []]
  let raw := data claim source
  let .arr [.bool true,req,plan] ← request "pack.attestationRoute" (input raw) |
    throw (IO.userError "attestation route")
  unless plan.text "url" == uri ++ path && req.text "method" == "GET" do
    throw (IO.userError "attestation endpoint")
  for s in [data claim (uri ++ "outside"),data (.arr [.null,.obj [],.bool true]) source,.null] do
    let .error _ := PackAttest.route (input s) | throw (IO.userError "unsafe attestation")
  let .ok subject := PackAttest.read raw | throw (IO.userError "attestation subject")
  unless PackAttest.exact subject && subject.metadata.integrity == some measured.render do
    throw (IO.userError "unbound attestation")
  let .error bad := PackAttest.prepare (.arr [raw,.obj [("attestations",.arr [])],.arr [],
      .str "/home/u/cache",.bool true]) | throw (IO.userError "empty proof")
  unless bad.code == "EATTESTATIONSUBJECT" do throw (IO.userError "attestation failure")
  for (path,allowed) in [("/home/u",false),("/home/u/.npm/_tuf",true),("/home/ux/cache",false),
      ("/home/u/p/trust",false),("/home/u/.npm/../other",false),("cache",false)] do
    unless PackAttest.permitted "/home/u" "/home/u/p" path == allowed do
      throw (IO.userError "trust roots")

def packGit : IO Unit := do
  let sha := String.ofList (List.replicate 40 'a')
  let input := fun name mode first => Json.arr [.str "/work",.str "/home",.str name,
    .obj [("git",.str mode)],.bool first]
  let spec := "gitlab:org/w#" ++ sha
  let raw := input spec "root" true
  let job ← request "pack.git" raw
  let url := "https://gitlab.com/api/v4/projects/org%2Fw/repository/archive.tar.gz?sha=" ++ sha
  unless job.text "resolved" == "git+ssh://git@gitlab.com/org/w.git#" ++ sha &&
      (job.get "target").text "resolved" == url do throw (IO.userError "Git archive target")
  let .ok h := PackGit.request (.arr [raw,.str "/build/cache",.str ""]) |
    throw (IO.userError "hosted archive request")
  unless h.pin.sha.text == sha && h.pin.target.expected.isNone do
    throw (IO.userError "archive pin")
  for value in [input spec "root" false,input spec "none" true,input "local" "all" true,
      input "gh/alpha#main::path:../bad" "all" false,input "git+https://u:key@example.test/p" "all" false,
      .null,.arr []] do
    let .error _ := PackGit.read value | throw (IO.userError "invalid Git archive")
  for data in [Json.arr [raw,.str "/",.str ""],.arr [input "gh/alpha#main" "all" true,.str "/cache",.str ""]] do
    let .error _ := PackGit.request data | throw (IO.userError "unpinned Git target or cache root")

def packGitStore : IO Unit := do
  let base := "git+file:///work/repo#"
  let input := fun ref root => Json.arr [.arr [.str "/work",.str "/home",.str (base ++ ref),
    .obj [],.bool root],.str "/build/cache",.str "",.obj []]
  let sha := String.ofList (List.replicate 40 'b')
  let some id := Package.GitSource.id? sha | throw (IO.userError "literal ID")
  let .ok j := PackGitStore.request (input "semver:^1::path:sub" true) |
    throw (IO.userError "Git subdirectory")
  let expected := base ++ sha ++ "::path:sub"
  let pkg := Json.obj [("_resolved",.str "file:///elsewhere"),("name",.str "p")]
  let .ok info := PackGitStore.metadata j id pkg | throw (IO.userError "pinned reference")
  unless info.body.isEmpty && info.metadata.text "resolved" == expected do
    throw (IO.userError "store metadata")
  let .ok again := PackGitStore.request (input (sha ++ "::path:sub") false) |
    throw (IO.userError "reopen pinned repository")
  unless again.dir == j.dir && again.source.subdir == "sub" do throw (IO.userError "Git store path")
  for ref in ["main","semver:*",sha.take 9 |>.toString,"",sha ++ "::path:../elsewhere"] do
    let .error _ := PackGitStore.request (input ref false) | throw (IO.userError "unpinned checkout")
  for raw in [base ++ sha, expected ++ "/other", "git+file:///work/lib#" ++ sha ++ "::path:sub",
      base ++ String.ofList (List.replicate 40 'a') ++ "::path:sub","not-a-git-reference"] do
    let .error _ := PackGitStore.confirm j id raw | throw (IO.userError "changed Git selection")

def packGitRetry : IO Unit := do
  let check := fun (v : Json) (expected : PackGitRetry.Plan) => do
    let .ok p := PackGitRetry.plan v | throw (IO.userError "valid Git retry options rejected")
    unless p == expected do
      throw (IO.userError s!"Git waits {repr p}, expected {repr expected}")
  let retry := fun v => Json.obj [("retry", v)]
  check (.obj []) ⟨[1000, 10000], none⟩
  check (.obj [("fetchRetries", .num 0), ("fetchRetryMintimeout", .num 2)]) ⟨[2, 20], none⟩
  check (retry (.obj [])) ⟨[1000, 2000], none⟩
  check (retry (.obj [("retries", .num 0)])) ⟨[], none⟩
  check (retry (.arr [.num 12, .num 5, .num 3])) ⟨[12, 5], none⟩
  check (retry (.arr [.num 0, .num 2147483648])) ⟨[1, 1], none⟩
  for count in [0, 1] do
    check (retry (.obj [("retries", .num count), ("minTimeout", .num 3), ("forever", .bool true),
      ("maxRetryTime", .num 15)])) ⟨[3, 3], some 15⟩
  let invalid := retry (.obj [("minTimeout", .num 9), ("maxTimeout", .num 3)])
  let .error e := PackGitRetry.plan invalid | throw (IO.userError "accepted invalid retry bounds")
  unless e.message == "minTimeout is greater than maxTimeout" do throw (IO.userError e.message)

def packGitNetwork : IO Unit := do
  let sha := String.ofList (List.replicate 40 'a')
  let other := String.ofList (List.replicate 40 'b')
  let .some id := Package.GitSource.id? sha | throw (IO.userError "Git ID")
  let base := "git+https://repo.example/path/project.git#"
  let input := fun ref root offline ca mode => Json.arr [
    .arr [.str "/work",.str "/home",.str (base ++ ref),.obj [],.bool root],
    .str "/build/cache",.str "",.obj [],.bool offline,.str ca,mode]
  let .ok j := PackGitNetwork.request (input "main::path:dir" true false "/home/ca.pem" .null) |
    throw (IO.userError "Git HTTPS source")
  let refs : List Package.GitSource.Ref := [⟨"HEAD",other⟩,⟨"refs/heads/stable",sha⟩,
    ⟨"refs/tags/v1.0.0",other⟩,⟨"refs/tags/v1.0.0^{}",sha⟩]
  let .ok msg := PackGitNetwork.metadata j refs id (.obj [("hint",.str "-b")]) |
    throw (IO.userError "Git branch")
  let ref := sha ++ "::path:dir"
  unless msg.metadata.text "resolved" == base ++ ref && msg.metadata.text "hint" == "stable" do
    throw (IO.userError "unexpected Git follow-up")
  let .ok job := PackGitNetwork.request (input ref false false "" (msg.metadata.get "hint")) |
    throw (IO.userError "Git follow-up")
  unless job.hint == .branch "stable" && job.endpoint == j.endpoint do throw (IO.userError "Git origin")
  for (name,range,mode) in [("HEAD",false,Package.GitRemote.Clone.bare),("other",false,.mirror),
      ("v1.0.0",false,.branch "v1.0.0"),(sha,true,.branch "v1.0.0"),(sha,false,.branch "stable"),
      ("refs/tags/v1.0.0",false,.branch "v1.0.0"),("HEAD~1",false,.mirror)] do
    unless Package.GitRemote.discovery refs name range == mode do throw (IO.userError ("ref " ++ name))
  let .error e := PackGitNetwork.request (input "main" true true "" .null) |
    throw (IO.userError "offline Git connection")
  unless e.code == "ENOTCACHED" do throw (IO.userError "offline policy")
  for value in [input "main" false false "" .null, input ref false false "/unsafe\npath" .null,
      input ref false false "" (.str "--bare"),input ref false false "" (.str "../untrusted"),
      input ref false false "" (.str "HEAD@{2}"),input ref false false "" (.num 0)] do
    let .error _ := PackGitNetwork.request value | throw (IO.userError "unsafe clone")
  for (host,depth) in [("github.com",true), ("gitlab.com",true), ("gist.github.com",true),
      ("bitbucket.org",true),("git.sr.ht",false),("other.example",false),
      ("github.com.evil",false),("github.com:443",false)] do
    let .ok d := PackGitNetwork.shallow {job.endpoint with authority := host} .null |
      throw (IO.userError "Git depth")
    unless d == depth do throw (IO.userError host)
  for (raw,seen,depth,again) in [(input ref false false "" .null,true,true,true),
      (input ref false false "" .null,false,true,false),(input "main" true false "" .null,true,false,false)] do
    let .ok t := PackGitNetwork.dispatch (.arr [raw,.bool depth,.bool seen]) |
      throw (IO.userError "Git transfer")
    unless t.shallow == depth && t.reuse == again do throw (IO.userError "repeated Git selection")
  let .error _ := PackGitNetwork.transfer job (.str "1") false | throw (IO.userError "Git depth type")
  for raw in [base ++ sha,base ++ other ++ "::path:dir","git+https://other.example/p#" ++ ref,
      "git+file:///work/repo#" ++ ref] do
    let .error _ := PackGitNetwork.confirm job id raw | throw (IO.userError "changed Git URL")

def gitFallback : IO Unit := do
  let sha := String.ofList (List.replicate 40 'a')
  let data := fun raw offline => Json.arr [.arr [.arr [.str "/work",.str "/home",.str raw,
    .obj [],.bool true],.str "/cache",.str "",.obj [],.bool offline,.str "",.null],.null,.bool false]
  let spec := "gh/project#" ++ sha
  for n in [0,200,301,307,399,400,404,410,500,599,600] do
    let reply := PackGitFallback.http n (data spec false)
    unless reply.isOk == (n >= 400 && n < 600) do throw (IO.userError "HTTP recovery")
  for input in [data spec true, data "gh/project#main" false,
      data ("git+https://git.example/p#" ++ sha) false,data ("git+file:///repo#" ++ sha) false] do
    let .error _ := PackGitFallback.http 404 input | throw (IO.userError "Git recovery policy")
  let html := "<html>sign in</html>".toUTF8
  let request := Json.arr [data spec false,.null]
  unless (PackGitFallback.fallback request html).isOk do throw (IO.userError "unrecognized Git reply")
  let tar := Archive.Writer.header (Archive.Writer.split "package/package.json") 420 7 48
  for blocked in [tar, .empty, ⟨#[31,139,42]⟩, Archive.Writer.zeroes 512, html ++ tar] do
    let .error _ := PackGitFallback.fallback request blocked | throw (IO.userError "unwanted recovery")
  for message in ["unsafe archive path","truncated tar entry","archive exceeds input limit",
      "archive exceeds expanded size limit","invalid gzip stream"] do
    unless (PackGitFallback.archiveError html message).details.isEmpty do
      throw (IO.userError "archive rejection")
  unless (PackGitFallback.archiveError html "invalid tar header").details ==
      [("retryGit",.bool true)] do throw (IO.userError "Git format diagnosis")
  let .ok t := PackGitFallback.dispatch (.arr [data spec false,.str "404"]) |
    throw (IO.userError "Git recovery for known provider")
  unless t.job.endpoint.url == "https://github.com/gh/project.git" && !t.reuse && t.shallow do
    throw (IO.userError "Git recovery endpoint")
  let some id := Package.GitSource.id? sha | throw (IO.userError "test commit")
  let some other := Package.GitSource.id? (String.ofList (List.replicate 40 'b')) |
    throw (IO.userError "other test commit")
  unless (PackGitFallback.verify t.job.source id).isOk do throw (IO.userError "expected revision")
  let .error err := PackGitFallback.verify t.job.source other | throw (IO.userError "changed commit")
  unless err.code == "EGITCHECKOUT" do throw (IO.userError "revision mismatch")

def prepareGit : IO Unit := do
  let opts := Json.obj [("ignore",.bool false),("custom",.bool false),("all",.bool true),
    ("offline",.bool true),("before",.str "2000-01-02T00:00:00.000Z")]
  let ref := "git+file:///work/repo#" ++ String.ofList (List.replicate 40 'a')
  let pkg := Json.obj [("scripts",.obj [("prepare",.str "test")]),("allowScripts",.obj [(ref,.bool true)])]
  let check := fun settings => (PackGitPrepare.schedule "/home" ref settings pkg).toOption
  let denied := (opts.set "all" (.bool false)).set "allow" (.obj [(ref,.bool false)])
  unless check opts == some (.install [ref]) && check .null == some .passive &&
      check (opts.set "history" (.str ref)) == some .directory &&
      check (opts.set "history" (.str (String.join (List.replicate 32 "x\n")))) == none &&
      check (opts.set "custom" (.bool true)) == none && check denied == some .passive &&
      check (opts.set "ignore" (.bool true)) == some .passive &&
      check (opts.set "all" (.str "true")) == some .passive &&
      check (opts.set "ignore" (.num 0)) == some .passive do
    throw (IO.userError "Git script control")
  let reply := PackGitPrepare.operation "/cache/_cacache" ref opts (some ["a",ref])
  unless reply.metadata.text "history" == "a\n" ++ ref &&
      (reply.metadata.get "args").items.filterMap Json.string? == ["install","--force","--cache=/cache",
        "--prefer-offline=false","--prefer-online=false","--offline=true","--before=2000-01-02T00:00:00.000Z",
        "--no-progress","--no-save","--no-audit","--include=dev","--include=peer","--include=optional",
        "--no-package-lock-only","--no-dry-run","--global=false"] do
    throw (IO.userError "Git child arguments")
  let cwd := PackGitPrepare.workspace "/cache"
  unless cwd "/cache/tmp/git-clone8K56fT" do throw (IO.userError "API workspace")
  for path in ["/cache/tmp/git-clone12345","/cache/tmp/git-clone1234567","/cache/tmp/git-clone123/..",
      "/cache/tmp/git-clone1234.5","/cache/tmp/git-clone12345字","/cache2/tmp/git-clone123456"] do
    if cwd path then throw (IO.userError ("Invalid workspace " ++ path))

def packInput : IO Unit := do
  let plan := fun name raw policy => Json.arr [
    .str "/app",.str "/home",.str "work/./pkg",name,.str raw,policy,.bool false,.bool true]
  let frame := fun name raw => request "pack.input" (plan name raw (.obj []))
  for (arg,route) in [("file:.", "directory"), ("x.tgz", "file"), ("@foo/p", "registry"),
      ("alias@npm:@foo/p@1", "registry"),("https://example.org/one.tgz", "remote"),
      ("git+file:///tmp/repo", "git")] do
    let .arr [.str actual,.str raw,data] ← frame .null arg | throw (IO.userError "Pack route shape")
    unless raw == arg && actual == route && data.get "write" == .bool true &&
        data.get "hooks" == .bool (route == "directory") do throw (IO.userError ("Pack route " ++ arg))
  let .arr [.str "directory",.str "p@../src",entry] ← frame (.str "p") "../src" |
    throw (IO.userError "Explicit directory")
  unless entry.text "fetch" == "/app/work/src" do throw (IO.userError "Directory base")
  let .error e := PackInput.plan (plan (.str "p") "https://example.org/p.tgz" (.obj [("remote",.str "none")])) |
    throw (IO.userError "Expected remote denial")
  unless e.code == "EALLOWREMOTE" do throw (IO.userError "Remote denial code")
  let .ok g := Package.Spec.parse ⟨"/app","/home"⟩ "git+file:///tmp/repo" | throw (IO.userError "Git parse")
  let spoof := {g with request := {g.request with raw := "git+file:///other"}}
  if (PackInput.decideSource ⟨"/app","/home"⟩ spoof (.obj []) false true).isOk then
    throw (IO.userError "Git replayed at another address")

def diffFormat : IO Unit := do
  for (name,expected) in [("a/image.png///",false),(".png",false),(".foo.png",true),
      ("file.JPG",true),("file",true),("",true)] do
    unless (← request "diff.text" (.arr [.str name,.bool false])) == .bool expected &&
        (← request "diff.text" (.arr [.str name,.bool true])) == .bool true do
      throw (IO.userError "diff extension check")
  let opts := fun n => Json.arr [.str n,.bool false,.bool false,.bool true,.bool false,
    .str "",.str "",.str ""]
  let input := fun opt rows => Json.arr [opt,.str "a",.str "b",.arr rows]
  let side := fun mode => Json.arr [.str "",.str mode]
  let a := side "100644"
  let b := side "100755"
  let rows := [Json.arr [.str "z",.null,a],.arr [.str "a",a,a],.arr [.str "x",a,b],
    .arr [.str "f",a,.null],.arr [.str "z",.null,a]]
  unless (← request "diff.format" (input (opts "0") rows)) == .str "z\nx\nf\nz" do
    throw (IO.userError "diff name order")
  for raw in [input (opts "NaN") rows,input (opts "0") (rows ++ [.null]),
      input (opts "1") [.arr [.str "ignored",.arr [.str "only"],a]]] do
    let .error e ← Runtime.Api.dispatch "diff.format" raw | throw (IO.userError "diff shape")
    unless e.code == "EAPIPROTOCOL" do throw (IO.userError "diff protocol error")

def diffUntar : IO Unit := do
  let some z := (Vnpm.Archive.path "package/z").toOption.join | throw (IO.userError "z")
  let some a := (Vnpm.Archive.path "package/a").toOption.join | throw (IO.userError "a")
  let entries : Array Vnpm.Archive.Entry := #[
    {path := z,bytes := "old".toUTF8,mode := 0o600}, {path := a,bytes := .empty,mode := 0o600},
    {path := z,bytes := "latest".toUTF8,mode := 0o755}]
  let .ok data := Vnpm.Archive.Writer.write entries | throw (IO.userError "tar bytes")
  let fetch := Runtime.ApiWire.dispatch "diff.untar"
  let rz := Json.arr [.str "z",.str "latest",.str "100755"]
  let ra := Json.arr [.str "a",.str "",.str "100600"]
  for (paths,rows) in [([], [rz,ra]), (["a"],[ra]), ([".\\z"],[rz]), (["no"],[])] do
    let .ok p ← fetch (.arr (paths.map Json.str)) data | throw (IO.userError "tar view")
    unless p.metadata == .arr rows && p.body.isEmpty do throw (IO.userError "tar order")
  for (paths,bytes,code) in [(Json.arr [.null],data,"EAPIPROTOCOL"),
      (.arr [],data.extract 0 513,"EDIFFUNTAR"),(.arr [],ByteArray.mk #[31,139,99],"EDIFFUNTAR")] do
    let .error e ← fetch paths bytes | throw (IO.userError "tar error")
    unless e.code == code do throw (IO.userError "tar failure code")

open Vnpm.Archive.Installed in
def installedDiff : IO Unit := do
  let top := "/path"
  let dir := "/path/node_modules/@scope/name"
  let route := fun path origin => request "diff.route"
    (.arr [.str top,.str "/home",.str top,.str path,.str origin])
  unless (← route dir "x@1") == .arr [.str dir,.bool true] &&
      (← route (dir ++ "/sub") "@") == .arr [.null,.bool false] &&
      (← route "https://example.test/a.tgz" "file:.") == .arr [.null,.bool false] do
    throw (IO.userError "diff source")
  for name in ["/project","relative","/path/node_modules/p.tgz"] do
    unless (DiffTarball.installed top name .null).isOk == false do throw (IO.userError "invalid path")
  let some path := (Vnpm.Archive.path "package/lib/tool").toOption.join | throw (IO.userError "tool")
  let some name := (Vnpm.Archive.path "package/lib/hard").toOption.join | throw (IO.userError "hard")
  let some sub := (Vnpm.Archive.path "package/lib").toOption.join | throw (IO.userError "lib")
  let some sym := (Vnpm.Archive.path "package/lib/链接").toOption.join | throw (IO.userError "sym")
  let files : Array Member := #[⟨sub,0o755,.directory⟩,⟨path,0o644,.file "v".toUTF8⟩,
    ⟨name,0o644,.hard path⟩,⟨sym,0o755,.symbolic "../lib/tool"⟩]
  let .ok packet := DiffTarball.emit files 16000 | throw (IO.userError "installed tar")
  let .ok found := inspect packet.body | throw (IO.userError "installed tar decode")
  unless found == files.map Member.view do throw (IO.userError "installed tar metadata")
  for link in ["","/top","../../tool","lib/../../tool","c:\\data"] do
    if (DiffTarball.emit #[⟨sym,0o755,.symbolic link⟩] 16000).isOk then
      throw (IO.userError "escaping link accepted")
  unless !(DiffTarball.emit #[] 16000).isOk && !(DiffTarball.emit files (packet.body.size-1)).isOk do
    throw (IO.userError "installed archive limits")

def diffSource : IO Unit := do
  let dir := "/app/pkg"
  let url := "https://example.org/pkg.tgz"
  let root := fun src p => Json.arr [.str "/app",.str "/home",.str "pkg",.null,.str src,p]
  let denied := Json.obj [("directory",.str "none"),("remote",.str "none")]
  let .ok (.arr [.str "directory",.str ".",entry]) ← Runtime.Api.dispatch "diff.input" (root "." (.obj []))
    | throw (IO.userError "diff directory input")
  unless entry.text "fetch" == dir && entry.get "hooks" == .bool false do
    throw (IO.userError "diff manifest must be passive")
  let .error err ← Runtime.Api.dispatch "diff.input" (root "." denied) |
    throw (IO.userError "unexpected local override")
  unless err.code == "EALLOWDIRECTORY" do throw (IO.userError "wrong diff policy failure")
  let next := fun path kind policy settings =>
    Json.arr [.str "/app",.str "/home",.str path,.str kind,policy,.obj settings,.bool false]
  let on := [("ignore",Json.bool false)]
  let refusal := ("allow",Json.obj [("file:/app/pkg",.bool false)])
  for (settings,hooks) in [([],false),(on,true),([("ignore",.str "false")],false),
      (refusal :: on,false),(("all",.bool true) :: refusal :: on,true)] do
    let item ← request "diff.transfer" (next dir "directory" (.obj []) settings)
    unless item.get "hooks" == .bool hooks && item.get "write" == .bool false do
      throw (IO.userError "diff prepare permission")
  let remote ← request "diff.transfer" (next url "registry" denied on)
  unless remote.get "hooks" == .bool false && remote.text "fetch" == url do
    throw (IO.userError "registry diff URL")
  for (input,code) in [(next url "remote" denied on,"EALLOWREMOTE"),
      (next dir "registry" denied on,"EDIFFSOURCE"),(next "." "directory" (.obj []) on,"EDIFFSOURCE"),
      (next url "git" denied on,"EDIFFSOURCE"),(.null,"EAPIPROTOCOL")] do
    let .error e ← Runtime.Api.dispatch "diff.transfer" input | throw (IO.userError "diff target accepted")
    unless e.code == code do throw (IO.userError "wrong diff target failure")

def diffPair : IO Unit := do
  let some x := (Vnpm.Archive.path "package/x").toOption.join | throw (IO.userError "x")
  let some y := (Vnpm.Archive.path "package/y").toOption.join | throw (IO.userError "y")
  let some z := (Vnpm.Archive.path "package/z").toOption.join | throw (IO.userError "z")
  let file := fun path (text : String) => ({path,mode := 0o644,bytes := text.toUTF8} : Vnpm.Archive.Entry)
  let .ok a := Vnpm.Archive.Writer.write #[file z "old", file x "same", file z "new"] |
    throw (IO.userError "before")
  let .ok b := Vnpm.Archive.Writer.write #[file x "same", file y "add", file z "old"] |
    throw (IO.userError "after")
  let call := fun (a b : ByteArray) (filters : List String) (len : Nat) =>
    Runtime.ApiWire.dispatch "diff.compare" (.arr [
      .arr [.str "3",.bool false,.bool false,.bool true,.bool false,.str "",.str "",.str ""],
      .arr (filters.map Json.str),.arr [.str "1",.str (toString len)],
      .arr [.str "2",.str (toString b.size)]]) (a ++ b)
  for (left,right,paths,want) in [(a,b,[],"z\ny"),(b,a,[],"y\nz"),(a,a,[],""),(a,b,["z"],"z"),
      (a,b,["x"],"")] do
    let .ok reply ← call left right paths left.size | throw (IO.userError "comparison")
    unless reply.metadata == .str want && reply.body.isEmpty do throw (IO.userError "double tar order")
  for (left,right,len,want) in [(a,b,a.size+1,"EAPIPROTOCOL"),(a,b,0,"EAPIPROTOCOL"),
      (a,.empty,a.size,"EDIFFUNTAR"),(.empty,b,0,"EDIFFUNTAR")] do
    let .error e ← call left right [] len | throw (IO.userError "comparison failure")
    unless e.code == want do throw (IO.userError "comparison error code")

def diffBuffers : IO Unit := do
  let call := fun name (a b : Json) names =>
    let options := Json.arr [.str "3",.bool false,.bool false,.bool names,.bool false,.str "",.str "",.str ""]
    let side := fun v => Json.arr [v,.str "100644"]
    Json.arr [options,.str "1",.str "2",.arr [.arr [.str name,side a,side b]]]
  let a := Json.bool false
  let b := Json.bool true
  let check := fun f x y z => request "diff.format" (call f x y z)
  unless (← check "file.jpg" a a false) == .str "" && (← check "file.js" b b false) == .str "" &&
      (← check "file.jpg" a b false) ==
        .str "diff --git a/file.jpg b/file.jpg\nindex v1..v2 100644\n--- a/file.jpg\n+++ b/file.jpg" &&
      (← check "file.js" a (.str "") true) == .str "file.js" do
    throw (IO.userError "binary equality or identity")
  for next in [b,.str "",.str "x"] do
    let .error e ← Runtime.Api.dispatch "diff.format" (call "file.js" a next false) |
      throw (IO.userError "unexpected textual buffer")
    unless e.name == "TypeError" && e.code.isEmpty && e.message == "value.split is not a function" do
      throw (IO.userError "incorrect buffer error")

def withdrawal : IO Unit := do
  let raw := Json.str "@s/p@1.2.3"
  let spec := Json.arr [.str "@s/p",.str "1.2.3"]
  let target := Json.arr [.str "/@s%2fp",raw]
  unless (← request "withdraw.start" raw) == target && (← request "withdraw.start" spec) == target do
    throw (IO.userError "unpublish spec")
  let compact := Json.obj [("name",.str "@s/p"),("version",.str "1.2.3"),("_rev",.str "old"),
    ("dist-tags",.obj [("latest",.str "1.2.3")])]
  let base := "https://registry.test/r/"
  let file := "@s/p/-/p-1.2.3.tgz"
  let dist := Json.obj [("dist",.obj [("tarball",.str (base ++ file))])]
  let pkg := compact.set "versions" (.obj [("1.2.3",dist),("1.2.1",.obj [])])
  let plan := fun p dry => Json.arr [raw,.str base,p,.bool dry]
  let skip := Json.arr [.str "skip"]
  let path := Json.str "/@s%2fp/-rev/old"
  unless (← request "withdraw.plan" (plan pkg true)) == skip &&
      (← request "withdraw.plan" (plan compact false)) == .arr [.str "DELETE",path] do
    throw (IO.userError "unpublish deletion")
  let .arr [.str "PUT",url,doc,.str archive] ← request "withdraw.plan" (plan pkg false) |
    throw (IO.userError "unpublish update")
  unless url == path && archive == file && (doc.get "dist-tags").text "latest" == "1.2.1" &&
      ((doc.get "versions").get? "1.2.3").isNone && (← request "withdraw.plan" (plan doc false)) == skip do
    throw (IO.userError "unpublish revision")
  let remove := fun f p => Json.arr [raw,.str f,p]
  unless (← request "withdraw.remove" (remove file (doc.set "_rev" (.str "new")))) ==
      .str ("/" ++ file ++ "/-rev/new") do throw (IO.userError "new revision needed")
  for (method,data) in [("withdraw.start",.str "a@next"),("withdraw.start",.str "file:./a"),
      ("withdraw.plan",plan (compact.erase "version") false),
      ("withdraw.plan",plan (compact.set "time" (.obj [("1.0.0",.num 1)])) false),
      ("withdraw.plan",plan (pkg.set "_rev" (.str "../r")) false),
      ("withdraw.remove",remove "other" doc),("withdraw.remove",remove file pkg)] do
    let .error e ← Runtime.Api.dispatch method data | throw (IO.userError "unpublish expected refusal")
    unless e.code == "EUNPUBLISH" do throw (IO.userError "unpublish refusal code")

def submission : IO Unit := do
  let pkg := Json.obj [("name",.str "@s/p"),("version",.str "v1.2.3+build"),
    ("patchedDependencies",.obj []),("_nodeVersion",.str "old"),("dist",.obj [("shasum",.str "old")])]
  let registry := "https://example.test/selected/"
  let hints := Json.obj [("registry",.str "https://wrong.test/"),("spec",.str "@other/p"),
    ("registries",.obj [("@s:registry",.str registry)])]
  let args := fun manifest stage dry =>
    Json.arr [manifest,.str "24.1.0",.str "12",.str "restricted",.str "next",
      .arr [.str "sha256",.str "sha512"],.bool stage,.bool dry,hints]
  let some path := (Vnpm.Archive.path "package/package.json").toOption.join |
    throw (IO.userError "manifest path")
  let file := fun (m : Json) => ({path,mode := 0o644,bytes := m.render.toUTF8} : Vnpm.Archive.Entry)
  let .ok tar := Vnpm.Archive.Writer.write #[file pkg] | throw (IO.userError "publication fixture")
  for (stage,method,uri) in [(false,"PUT","@s%2fp"),(true,"POST","-/stage/package/@s%2fp")] do
    let input := args pkg stage false
    let p ← request "publish.plan" input
    unless p.text "base" == registry && p.text "url" == registry ++ uri && p.text "method" == method do
      throw (IO.userError "wrong publication endpoint")
    let .ok packet ← Runtime.ApiWire.dispatch "publish.prepare" input tar |
      throw (IO.userError "prepare publication")
    let .ok doc := Json.parse (String.fromUTF8! packet.body) | throw (IO.userError "document")
    let manifest := (doc.get "versions").get "1.2.3"
    let dist := manifest.get "dist"
    let part := (doc.get "_attachments").get "@s/p-1.2.3.tgz"
    unless packet.metadata == p && doc.text "access" == "restricted" &&
        (doc.get "dist-tags").text "next" == "1.2.3" && manifest.text "_id" == "@s/p@1.2.3" &&
        manifest.text "_nodeVersion" == "24.1.0" && manifest.text "_npmVersion" == "12" &&
        (manifest.get? "patchedDependencies").isNone &&
        dist.text "tarball" == "http://example.test/selected/@s/p/-/@s/p-1.2.3.tgz" &&
        dist.text "shasum" == Binary.hex (← Runtime.digest .sha1 tar) &&
        dist.text "integrity" == (← Runtime.measure .sha512 tar).render &&
        part.text "data" == Binary.base64 tar && part.get "length" == .num tar.size do
      throw (IO.userError "publication bytes")
  let privatePkg := pkg.set "private" (.bool true)
  let extended := pkg.set "packageExtensions" .null
  for (files,code) in [(#[file privatePkg],"EPRIVATE"),(#[file extended],"EPACKAGEEXTENSIONS"),
      (#[file pkg,file pkg],"TAR_BAD_ARCHIVE"),(#[],"TAR_BAD_ARCHIVE")] do
    let .ok bytes := Vnpm.Archive.Writer.write files | throw (IO.userError "bad archive fixture")
    let .error e ← Runtime.ApiWire.dispatch "publish.prepare" (args pkg false false) bytes |
      throw (IO.userError "unexpected publication")
    unless e.code == code do throw (IO.userError ("unexpected archive error " ++ e.code))
  for (bad,code) in [(args privatePkg false false,"EPRIVATE"),(args extended true true,"EPACKAGEEXTENSIONS"),
      (args pkg true true,"EDRYRUN"),(args (pkg.set "name" (.str "foo")) false false,"EUNSCOPED"),
      (args (pkg.set "version" (.str "bad")) false false,"EBADSEMVER"),(.null,"EAPIPROTOCOL")] do
    let .error e ← Runtime.ApiWire.dispatch "publish.prepare" bad .empty |
      throw (IO.userError "unexpected public manifest")
    unless e.code == code do throw (IO.userError ("unexpected manifest error " ++ e.code))
  unless Submission.fits 8 6 && !Submission.fits 8 7 && !Submission.fits 3 1 do
    throw (IO.userError "base64 limit")

def publicationProof : IO Unit := do
  let pkg := Json.obj [("name",.str "@s/p"),("version",.str "1.0.0")]
  let hints := Json.obj [("registry",.str "https://registry.test/")]
  let fields := Json.arr [pkg,.str "24",.null,.null,.str "latest",.arr [.str "sha512"],
    .bool false,.bool false,hints]
  let some path := (Vnpm.Archive.path "package/package.json").toOption.join |
    throw (IO.userError "publication proof path")
  let archive := fun (m : Json) => Vnpm.Archive.Writer.write #[{path,mode := 420,bytes := m.render.toUTF8}]
  let .ok raw := archive pkg | throw (IO.userError "unsigned fixture")
  let .ok other := archive (pkg.set "description" (.str "changed")) | throw (IO.userError "changed fixture")
  let binary := Runtime.ApiWire.dispatch
  let args := fun generate supplied offline => Json.arr [fields,.bool generate,.bool supplied,.bool offline]
  for (arg,code) in [(args true true false,"EUSAGE"),(args true false true,"ENOTCACHED"),
      (args false true true,"ENOTCACHED"),(args false false false,"EAPIPROTOCOL"),(.null,"EAPIPROTOCOL")] do
    let .error e ← binary "publish.subject" arg raw | throw (IO.userError "unexpected subject")
    unless e.code == code do throw (IO.userError "subject permission")
  let .ok job ← binary "publish.subject" (args false true false) raw | throw (IO.userError "subject")
  let s := job.metadata.get "subject"
  unless s.text "name" == "pkg:npm/%40s/p@1.0.0" &&
      (s.get "digest").text "sha512" == Binary.hex (← Runtime.digest .sha512 raw) &&
      job.metadata.text "kind" == "supplied" do throw (IO.userError "unbound subject")
  let makeBundle := fun (items : List Json) =>
    let payload := Binary.base64 (Json.obj [("subject",.arr items)]).render.toUTF8
    Json.obj [("mediaType",.str "test/🛠"),("dsseEnvelope",.obj [("payload",.str payload)])]
  let b := makeBundle [s]
  unless (← request "publish.inspect" (.arr [s,b])) == .bool true do throw (IO.userError "inspect")
  for malformed in [Json.null,makeBundle [],makeBundle [s,s],makeBundle [s.set "name" (.str "x")],
      makeBundle [s.set "digest" (.obj [])]] do
    let .error _ ← Runtime.Api.dispatch "publish.inspect" (.arr [s,malformed]) |
      throw (IO.userError "malformed bundle not rejected")
  let frame := Json.arr [fields,b]
  let .ok reply ← binary "publish.attach" frame raw | throw (IO.userError "fixture attachment")
  let .ok doc := Json.parse (String.fromUTF8! reply.body) | throw (IO.userError "attachment JSON")
  let parts := doc.get "_attachments"
  unless parts.get "@s/p-1.0.0.sigstore" == Registry.Provenance.attachment b &&
      parts.get "@s/p-1.0.0.tgz" == Registry.Publish.attachment raw do throw (IO.userError "attachment data")
  let .error e ← binary "publish.attach" frame other | throw (IO.userError "subject reuse")
  unless e.message == Registry.Provenance.wrongDigest do throw (IO.userError "subject mismatch")

def publishBuild : IO Unit := do
  let env := Json.obj [("GITHUB_ACTIONS",.bool true),("GITHUB_REPOSITORY",.str "org/proj"),
    ("ACTIONS_ID_TOKEN_REQUEST_URL",.bool true),("GITHUB_WORKFLOW_REF",.str "org/proj/w.yml@refs/tags/V"),
    ("SIGSTORE_ID_TOKEN",.bool true),("CI_JOB_TOKEN",.str "never-embedded")]
  let pkg := Json.obj [("name",.str "@s/p"),("version",.str "1.0.0")]
  let fields := fun access => Json.arr [pkg,.str "24",.null,access,.str "latest",.arr [.str "sha512"],
    .bool false,.bool false,.obj []]
  let permit := fun xs => request "publish.permission" (.arr xs)
  let yes := Json.bool true
  unless (← permit [fields .null,env]) == .str "/-/package/@s%2fp/visibility" &&
      (← permit [fields (.str "public"),env]) == .null &&
      (← permit [fields .null,env,yes]) == .str "GitHub Actions" do throw (IO.userError "visibility")
  for evidence in [Json.null,.str "true",.bool false,.obj [],.num 1] do
    let .error e ← Runtime.Api.dispatch "publish.permission" (.arr [fields .null,env,evidence]) |
      throw (IO.userError "visibility escalation")
    unless e.code == "EUSAGE" do throw (IO.userError "visibility code")
  let s := Registry.Provenance.Subject.mk "pkg:npm/%40s/p@1.0.0" "fixture"
  let .arr [.str media,.str text] ← request "publish.statement" (.arr [env,.arr [s.json]]) |
    throw (IO.userError "statement")
  unless media == "application/vnd.in-toto+json" && text.contains "w.yml" &&
      !text.contains "never-embedded" && !text.contains "SIGSTORE_ID_TOKEN" do
    throw (IO.userError "unexpected statement")
  let material := Json.obj [("tlogEntries",.arr [.obj [("logIndex",.num 42)]])]
  let bundle := fun (kind content : String) =>
    Json.obj [("verificationMaterial",material),("dsseEnvelope",.obj [("payloadType",.str kind),
      ("payload",.str (Binary.base64 content.toUTF8))])]
  let input := fun kind content => Json.arr [.str text,bundle kind content]
  unless (← request "publish.receipt" (input media text)) == .str "https://search.sigstore.dev/?logIndex=42" do
    throw (IO.userError "log index")
  for bad in [input media (text ++ " "),input "changed" text] do
    let .error e ← Runtime.Api.dispatch "publish.receipt" bad | throw (IO.userError "signer substitution")
    unless e.code == "EPROVENANCE" do throw (IO.userError "signer failure")

def execLookup : IO Unit := do
  let choose := fun xs name => request "exec.bin" (.arr [.arr xs,name])
  let key := fun k id active => Json.arr [.str k,.str id,.bool active]
  let a := key "a" "0" true
  let b := key "p" "1" true
  let n := Json.str "@s/p"
  for (rows,name,answer) in [([a,key "p" "0" true],n,Json.str "a"),([a,b],n,.str "p"),
      ([a,b],.null,.null),([a,key "p" "1" false],n,.null),([],n,.null),([b],.null,.str "p"),
      ([a,key "@/p" "1" true],.str "@/p",.str "@/p")] do
    unless (← choose rows name) == answer do throw (IO.userError "executable choice")
  let file := fun dir => Json.arr [.str (dir ++ "/node_modules/.bin"),.str (dir ++ "/node_modules/.bin/p")]
  let lookup := fun root => request "exec.paths" (.arr [.str "/X/Y",.str "p",.str "/x/y",root])
  let first := file "/X/Y"
  let second := file "/X"
  unless (← lookup (.str "/x")) == .arr [first,second] &&
      (← lookup (.str "/x/y")) == .arr [first] &&
      (← lookup (.str "/other")) == .arr [first,second,file ""] &&
      (← lookup .null) == .arr [first] do throw (IO.userError "local bin boundary")
  for (op,input) in [("exec.bin",Json.arr [.arr [.null],.null]),("exec.bin",.arr [.arr [],.num 1]),
      ("exec.paths",.arr [.str "relative",.str "x",.str "/path",.null]),
      ("exec.paths",.arr [.str "/a",.str "x",.str "/a/b",.null])] do
    let .error e ← Runtime.Api.dispatch op input | throw (IO.userError "bad lookup frame")
    unless e.code == "EAPIPROTOCOL" do throw (IO.userError "bad lookup code")

def execPolicy : IO Unit := do
  for strict in [false,true] do
    for ignore in [false,true] do
      for danger in [false,true] do
        let flags := Json.arr [.bool strict,.bool ignore,.bool danger]
        let check ← request "exec.required" flags
        unless check == .bool (strict && !ignore && !danger) do throw (IO.userError "script gate")
  let tree := fun path src isLink => Json.arr [
    .str "/root",.str "/root",.str path,.str "",.str "q",
    .obj [("version",.str "9"),("scripts",.obj [("prepare",.str "pre"),("install",.str "build")])],
    .null,.bool true,.str src,.arr [],.arr [],.bool true,.bool false,
    .bool false,.bool false,.bool isLink,.bool false,.bool false,.bool false,.bool true]
  let reg := tree "" "https://localhost/p/-/p-1.0.0.tgz" false
  let localPkg := tree "" "file:q" false
  let review := fun policy items => Json.arr [.str "/h",.obj policy,.arr items]
  for value in [true,false] do
    let ok ← request "exec.review" (review [("p",.bool value)] [reg,tree "" "file:q" true])
    unless ok == .null do throw (IO.userError "resolved policy")
  let .error err ← Runtime.Api.dispatch "exec.review" (review [("q",.bool true)] [localPkg,reg])
    | throw (IO.userError "manifest granted permission")
  unless err.code == "ESTRICTALLOWSCRIPTS" &&
      err.message.contains "2 package(s)" &&
      err.message.contains "\n  q@9 (install: build; prepare: pre)\n  q@9 (install: build)\n" do
    throw (IO.userError "preflight events")
  for invalidRow in [tree "relative" "" false,.null,.arr [],tree "/a\x00b" "" false] do
    let .error e ← Runtime.Api.dispatch "exec.review" (review [] [invalidRow])
      | throw (IO.userError "bad review item")
    unless e.code == "EAPIPROTOCOL" do throw (IO.userError "bad review frame")

def execRun : IO Unit := do
  let plan := fun shell cmd args => Json.arr [shell,.str "sh",.str cmd,.arr (args.map Json.str)]
  for (input,script,rest,change,interactive) in [
      (plan .null "" [],Json.null,[],"shift",true),
      (plan (.str "sh") "sh" ["a"],.str "sh",["a"],"keep",true),
      (plan .null "" ["$a","-v"],.str "'$a'",["-v"],"replace",false),
      (plan (.str "CMD.exe") "" ["a&b","x"],.str "^\"a^&b^\"",["x"],"replace",false),
      (plan (.str "x\\Pwsh.EXE") "" ["a’b","--"],.str "& 'a’’b' '--'",[],"encoded",false)] do
    unless (← request "exec.plan" input) == .arr [script,.arr (rest.map Json.str),.str change,.bool interactive] do
      throw (IO.userError "exec invocation")
  let .error e ← Runtime.Api.dispatch "exec.plan" (plan (.str "CMD") "" ["a%b"])
    | throw (IO.userError "cmd expansion accepted")
  unless e.code == "EINVALIDCOMMAND" do throw (IO.userError "cmd code")
  let markers ← request "exec.ciKeys" .null
  unless markers.items.contains (.str "BUILD_ID") do throw (IO.userError "CI marker")
  for (keys,off,node,value) in [(markers,true,"",false),(markers,false,"",true),
      (.arr [],false,"",false),(.arr [],false,"/app/.heroku/node/bin/node",true)] do
    unless (← request "exec.ci" (.arr [keys,.bool off,.str node])) == .bool value do
      throw (IO.userError "CI detection")
  for (active,tty,server,n) in [(true,true,true,1),(true,true,false,2),(false,true,false,0),
      (true,false,true,0)] do
    let response ← request "exec.prompt" (.arr [.bool active,.bool tty,.bool server])
    unless response.items.length == n do throw (IO.userError "prompt disposition")

def execLock : IO Unit := do
  let start ← request "exec.lockStart" .null
  unless start == .arr [.num 100,.num 1000] do throw (IO.userError "lock initial settings")
  let obs := fun dev ino t precise => Json.arr [.str dev,.str ino,.str t,.bool precise]
  let exact := obs "1" "9007199254740993" "1000000000" true
  for (active,other,ok) in [(false,exact,false),(true,exact,true),
      (true,obs "1" "9007199254740993" "1000000001" true,false),
      (true,obs "1" "9007199254740992" "1000000000" true,false),
      (true,obs "2" "9007199254740993" "1000000000" true,false),
      (true,obs "1" "9007199254740993" "1000000000" false,false)] do
    let decision ← request "exec.lockCheck" (.arr [.bool active,exact,other])
    unless decision == .bool ok do throw (IO.userError "strict lock observation")
  for (now,stale) in [("60999",false),("61000",false),("61001",true)] do
    let check ← request "exec.lockInspect" (.arr [.str now,.str "3200",exact])
    unless check == .arr [.bool stale,.num 5000] do throw (IO.userError "expiration boundary")

def execMatch : IO Unit := do
  let context := fun raw => Json.arr [.str "/cwd",.str "/h",.str "/root",.str raw]
  let file ← request "exec.request" (context "file:../other")
  unless file.items[4]? == some (.str "/other") do throw (IO.userError "directory canonicalization")
  let node := fun version top => Json.arr [.str "p",.str version,.str ("p@" ++ version),
    .bool top,.str "file:../x",.str "/real"]
  let rows := Json.arr [node "1.0.1" false,node "1.2.0" true,node "2.0.0" true]
  let resolvedEntry := fun path => Json.obj [("name",.str "p"),("_resolved",.str path)]
  let find := fun raw cache shallow pkg =>
    request "exec.find" (.arr [context raw,.bool cache,.bool shallow,pkg,rows])
  for (raw,cache,shallow,url,expected) in [
      ("p",false,false,"",Json.num 0),("p",true,false,"",.null),
      ("p",true,false,"/real",.num 0),("p",false,true,"",.num 1),
      ("p@1.2.0",true,false,"",.num 1),("p@^1",true,false,"",.null),
      ("p@^1",false,false,"",.num 0),("p@^2",false,true,"",.num 2),
      ("p@latest",false,false,"/real",.num 0),("p@latest",false,false,"",.null),
      ("file:../x",false,false,"/real",.null),("file:../x",true,false,"file:../x",.num 0)] do
    unless (← find raw cache shallow (resolvedEntry url)) == expected do throw (IO.userError ("exec " ++ raw))
  let scan := fun raw cache shallow =>
    request "exec.scan" (.arr [context raw,.bool cache,.bool shallow])
  let yes := Json.bool true
  let no := Json.bool false
  let version := Json.arr [.str "version",yes,no]
  let location := Json.arr [.str "resolved",yes,.arr [.str "realpath",yes,no]]
  for (raw,cache,shallow,mode,test) in [
      ("p",false,false,"name",yes), ("p",false,true,"name",.arr [.str "top",yes,no]),
      ("p@1.0.0",false,false,"name",.arr [.str "exact",yes,version]),
      ("p@1.0.0",true,false,"name",.arr [.str "exact",yes,no]),
      ("p@^1",false,false,"name",version), ("p@^1",true,false,"name",no),
      ("p",true,false,"source",location), ("p@latest",false,true,"source",location),
      ("file:../d",false,false,"fresh",no), ("file:../d",true,false,"source",location)] do
    unless (← scan raw cache shallow) == .arr [.str mode,test] do
      throw (IO.userError s!"exec live inventory {raw} {cache} {shallow}")
  for (kind,a,b,ok) in [("source","","",false),("source","/p","/p",true),
      ("version","1.2.3","^1",true),("version","1.2.3-rc.1","^1",false)] do
    unless (← request "exec.test" (.arr [.str kind,.str a,.str b])) == .bool ok do
      throw (IO.userError s!"exec compare {kind} {a} {b}")
  for (name,input) in [("exec.scan",Json.arr [context "p",yes]),("exec.test",.arr [.str "unknown",yes,no])] do
    let .error e ← Runtime.Api.dispatch name input | throw (IO.userError name)
    unless e.code == "EAPIPROTOCOL" do throw (IO.userError (name ++ " bad wire shape"))

def execSearch : IO Unit := do
  let one := Json.arr [.str "name"]
  let dir := Json.str "/project"
  let path := Json.str "/bin"
  let plan := fun packages project bin => request "exec.lookup" (.arr [.str "/cwd",.str "/home",
    one,packages,project,bin])
  unless (← plan one dir path) == .arr [.null,one,.bool false,.bool false] &&
      (← plan (.arr []) dir path) == .arr [.null,.arr [dir],.bool false,.bool true] &&
      (← plan (.arr []) .null path) == .arr [path,.arr [],.bool false,.bool false] &&
      (← plan (.arr []) .null .null) == .arr [.null,one,.bool true,.bool false] do
    throw (IO.userError "exec precedence")
  let .error err ← Runtime.Api.dispatch "exec.lookup"
    (.arr [.str "/cwd",.str "/home",one,.arr [.str "@p"],.null,.null])
    | throw (IO.userError "malformed package request")
  unless err.code == "EINVALIDTAGNAME" do throw (IO.userError s!"invalid source {err.code}")

def execCache : IO Unit := do
  let key := Json.arr [.str "/cache",.arr [.str "b",.str "a"],.arr [.str "a",.str "b"]]
  let record ← request "exec.record" (.arr [key,.str "{\"x\":1}"])
  unless record == .str "{\"x\":1,\"_npx\":{\"packages\":[\"b\",\"a\"]}}" do
    throw (IO.userError "cache record order")
  unless (← request "exec.record" (.arr [key,record])) == .null do throw (IO.userError "cache rewrite")
  for (tty,ci,ask) in [(false,false,false),(true,true,false),(true,false,true)] do
    let answer ← request "exec.confirm" (.arr [.arr [.str "a@",.str "b"],.null,.bool tty,.bool ci])
    unless answer.items.head? == some (.bool ask) do throw (IO.userError "prompt or warning")
  let .error err ← Runtime.Api.dispatch "exec.confirm" (.arr [.arr [.str "p@"],.bool false,.bool true,.bool false])
    | throw (IO.userError "implicit yes")
  unless err.message.endsWith "[\"p\"]" do throw (IO.userError "cancel message")
  let req := Json.arr [.str "/root",.str "/home",.str ".",.str "q@^1"]
  let registryFields := Json.arr [.str "_id",.str "name",.str "version"]
  let directFields := Json.arr [.str "_from"]
  for (raw,fields) in [("q@^1",registryFields), ("q@npm:r@~1",registryFields),
      ("file:../p",directFields), ("./p.tgz",directFields),
      ("https://example.test/p.tgz",directFields)] do
    let ctx := Json.arr [.str "/root",.str "/home",.str ".",.str raw]
    unless (← request "exec.add" (.arr [ctx])) == fields do
      throw (IO.userError s!"npx source fields: {raw}")
  let .error parseError ← Runtime.Api.dispatch "exec.add" (.arr [.str "p"])
    | throw (IO.userError "missing exec source context")
  unless parseError.code == "EAPIPROTOCOL" do throw (IO.userError parseError.code)
  let entry := fun id => Json.obj [("name",.str "q"),("version",.str "1.1.0"),("_id",.str id)]
  unless (← request "exec.add" (.arr [req,entry "q@1.1.0"])) == .str "q@1.1.0" do
    throw (IO.userError "added dependency")
  let .error e ← Runtime.Api.dispatch "exec.add" (.arr [req,entry "file:./p"])
    | throw (IO.userError "changed cache source")
  unless e.code == "EINVALIDTREE" do throw (IO.userError "cache source failure")

def broker : IO Unit := do
  let base := "https://registry.example/a/"
  let url := base ++ "p"
  let req : Registry.Http.Request := {url, headers := [("accept","text/plain")]}
  let .ok t := Broker.ticket 7 base req false | throw (IO.userError "metadata relay")
  unless t.json == .arr [.str "get",.str "7",.str url,.str base,.obj [("accept",.str "text/plain")]] do
    throw (IO.userError "metadata envelope")
  for u in ["https://registry.example/b/p","http://registry.example/a/p",
      "https://registry.example:8080/a/p","https://other.example/a/p"] do
    let .ok pub := Broker.ticket 0 base {req with url := u} false
      | throw (IO.userError "public metadata relay")
    unless pub.scope.isNone do throw (IO.userError "metadata scope")
  for u in ["file:/tmp/data",base ++ "../private","https://a:b@registry.example/a/p",url ++ "#frag"] do
    if (Broker.ticket 1 base {req with url := u} false).isOk then throw (IO.userError "unsafe URL")
  for pair in [("cookie","bad"),("Host","other"),("authorization","token"),("x-unknown","s"),
      ("accept","a\r\nb")] do
    if (Broker.ticket 1 base {req with headers := [pair]} false).isOk then
      throw (IO.userError "unchecked outgoing header")
  let bytes := ByteArray.mk #[0,255,127]
  let packet := fun (seq code : String) (hdrs : List Json) =>
    Json.arr [.str seq,.str url,.str code,.str "OK",.arr hdrs]
  let .ok r := Broker.reply 7 "http" (packet "7" "200" [.arr [.str "ETag",.str "a"]]) bytes
    | throw (IO.userError "metadata reply")
  unless r.body == bytes && r.headers == [("etag","a")] do throw (IO.userError "reply bytes")
  for m in [packet "7" "199" [],packet "6" "200" [],packet "7" "600" [],packet "7" "NaN" [],
      packet "7" "200" [.arr [.str "Cookie",.str "private"]],packet "7" "200" [.str "invalid"]] do
    if (Broker.reply 7 "http" m bytes).isOk then throw (IO.userError "invalid HTTP accepted")
  let err := Json.arr [.str "7",.str "ENOENT",.str "not found"]
  let .error e := Broker.reply 7 "failure" err .empty | throw (IO.userError "transport failure")
  unless e.code == "ENOENT" do throw (IO.userError "lost transport code")
  let .error e := Broker.reply 7 "failure" err bytes | throw (IO.userError "unexpected bytes")
  unless e == Broker.malformed do throw (IO.userError "failure envelope")
  let seen ← IO.mkRef ([] : List (Registry.Http.Request × Bool))
  let cl : Runtime.HttpClient.Client := {
    cfg := {},command := "install", platform := ⟨"24","linux","x64"⟩, headers := [],
    notices := ← IO.mkRef {}, proxy := {}, gitRefs := ← IO.mkRef [], nodeExe := ""
    relay := some fun q publicOnly => do
      seen.modify ((q,publicOnly) :: ·)
      return .ok r }
  let blocked := {cl with cfg := cl.cfg.set .cli {bindings := [("offline",.flag true)]}}
  for read in [(fun q s f => blocked.get q s f), (fun q s f => blocked.publicGet q s f)] do
    let .error f ← read req none false | throw (IO.userError "offline request")
    unless f.code == "ENOTCACHED" do throw (IO.userError "cache rejection")
    unless (← read req (some r) false).isOk do throw (IO.userError "offline cache hit")
  let .error e ← Runtime.HttpClient.attempt cl req none (some {method := .post})
    | throw (IO.userError "relay allowed direct access")
  unless e.code == "ENOTSUP" && (← seen.get).isEmpty do throw (IO.userError "unexpected transport")
  unless (← cl.get req).isOk && (← cl.publicGet req).isOk &&
      (← seen.get) == [(req,true),(req,false)] do throw (IO.userError "wrong relay")

def configText : IO Unit := do
  let raw := "\\${foo}\\\\${missing?}${foo}${bar}${x?}"
  let env := [("foo","${bar}"),("bar","值\\")]
  unless Config.interpolate env raw == "${foo}\\${bar}值\\" &&
      (← request "config.replace" (.str raw)) == .arr [
        .str "",.arr [.str "foo",.str "${foo}",.str "${foo}"],
        .str "\\",.arr [.str "missing",.str "",.null],
        .str "",.arr [.str "foo",.str "${foo}",.null],
        .str "",.arr [.str "bar",.str "${bar}",.null],
        .str "",.arr [.str "x",.str "",.null],.str ""] do
    throw (IO.userError "configuration variable plan")
  unless (← request "config.list" (.arr [.str " a , b,,",.str "　a\n, "])) ==
      .arr [.str "a",.str "b",.str "a"] &&
      !(ConfigText.scripts (.arr [.null])).isOk && !(ConfigText.replacements .null).isOk do
    throw (IO.userError "script list protocol")

def configType : IO Unit := do
  unless (← request "config.mask" (.arr [.str "text",.str "0o777"])) == .arr [.num 8,.str "777"] &&
      (← request "config.mask" (.arr [.str "text",.str "511"])) == .arr [.num 10,.str "511"] &&
      (← request "config.mask" (.arr [.str "floor",.str "512"])) == .bool false &&
      (← request "config.mask" (.arr [.str "text",.str "09"])) == .null &&
      (← request "config.semver" (.str "v1.2.3-a+1")) == .str "1.2.3-a" &&
      (← request "config.semver" (.str "1.2.3-01")) == .null &&
      !(ConfigType.mask (.arr [.str "other",.str "100"])).isOk &&
      !(ConfigType.descriptions (.bool true)).isOk do
    throw (IO.userError "config type validators")

def configFields : IO Unit := do
  let field := fun (list numeric : Bool) (s : String) => Json.arr [
    .bool false,.bool true,.bool false,.bool false,.bool numeric,.bool false,.bool list,.bool false,.str s]
  let rows := [field false false "  ",field true false " a\n\nb ",field false false "undefined",
    field false true "false"]
  unless (← request "config.fields" (.arr rows)) == .arr [
      .arr [.str "literal",.bool true],.arr [.str "list",.arr [.str "a",.str "b"]],
      .arr [.str "undefined"],.arr [.str "number",.arr [.str "false"],.null]] &&
      !(ConfigField.plan (.arr (rows ++ [.null]))).isOk do
    throw (IO.userError "field conversion order")

def configStore : IO Unit := do
  let store ← request "config.store" .null
  let some (.arr keys) := store.get? "owners" | throw (IO.userError "config store owners")
  unless keys.length == 128 && keys[0]? == some .null && keys[1]? == some (.str "default") &&
      keys[10]? == some (.str "user") && keys[127]? == some (.str "cli") &&
      !(ConfigStore.plan (.str "")).isOk do
    throw (IO.userError "config store priority")

def configNotice : IO Unit := do
  let unknown := fun src k => Json.arr [.str src,.str k,.bool false,.bool false]
  unless (← request "config.unknown" (unknown "cli" "s:bad")) == .arr [.str "bad",.null] &&
      (← request "config.unknown" (unknown "env" "local-prefix")) == .null &&
      (ConfigNotice.shorthand ["x","dd","v"] ["--","-x","-dd"]) == some "dd" &&
      !(ConfigNotice.flags (.arr [.str "check",.arr [.str "dd"],.arr [.str "-dd"]])).isOk &&
      !(ConfigNotice.unknown .null).isOk do
    throw (IO.userError "config notices")

def configLoad : IO Unit := do
  unless (← request "config.environment" (.arr [
      .arr [.str "npm_config__X_Y",.bool false],.arr [.str "npm_config_name",.bool true],
      .arr [.str "NPM_CONFIG_//HOST:Auth",.bool false]])) ==
      .arr [.str "_x-y",.null,.str "//HOST:Auth"] &&
      (← request "config.exclusive" (.arr [.str "env",.str "a",.str "b",.bool false,.bool true])) ==
        .bool false &&
      !(ConfigLoad.exclusive (.arr [.str "user",.str "a",.str "b",.bool false,.bool true])).isOk &&
      !(ConfigLoad.register (.arr [.str "global",.str "dup",.null,.str "user"])).isOk &&
      !(ConfigLoad.global (.arr [.bool true,.bool false,.bool true,.bool false])).isOk do
    throw (IO.userError "config input decisions")

def configRoot : IO Unit := do
  let root : ConfigRoot.Search := ⟨"/A/b/c",some "/A",none,false⟩
  let base := ConfigRoot.locate root [⟨"/A/b/c",false,true⟩,⟨"/A/b",true,false⟩]
  unless ConfigRoot.directories root == ["/A/b/c","/A/b"] && base.dir == some "/A/b/c" &&
      base.pkg == some false && base.candidates.map Config.Marker.path == ["/A/b"] &&
      (← request "config.project" (.arr [.bool false,.bool false])) == .null &&
      !(ConfigRoot.parse (.arr [.str "local",.null,.null,.bool false])).isOk do
    throw (IO.userError "workspace discovery order")

def configExport : IO Unit := do
  let .arr [.arr names,.arr policy] ← request "config.export"
      (.arr [.str "one-key",.str "_hidden",.str "@p:registry",.str "//example/:key"]) |
    throw (IO.userError "env export response")
  unless names == [.str "npm_config_one_key",.null,.null,.null] &&
      policy.length == 16 && policy[1]? == some (.bool true) &&
      policy[3]? == some (.bool false) && policy[8]? == some (.bool false) &&
      policy[12]? == some (.bool true) && !(ConfigExport.plan (.arr [.null])).isOk do
    throw (IO.userError "configuration environment export")

def configCredential : IO Unit := do
  let req := Json.arr [.str "set",.bool false,.bool true,.bool false,.bool true,.bool true]
  unless (← request "config.credential" req) == .arr [
        .arr [.str "delete",.str "always-auth"],
        .arr [.str "set",.str "certfile",.str "certfile"],
        .arr [.str "set",.str "keyfile",.str "keyfile"],
        .arr [.str "fail",.str "must include password"]] &&
      !(ConfigCredential.plan (.arr [.str "clear",.null])).isOk do
    throw (IO.userError "credential update order")

def configAuth : IO Unit := do
  let off := Json.arr [.bool false,.bool true]
  let flags := [off,off,off,off,.arr [.bool true,.bool false],off,.arr [.bool true,.bool true],off,off]
  let row := Json.arr [.str "user",.str "//host/",.arr flags]
  let .arr [.str msg,.arr [orphan,email]] ← request "config.auth" (.arr [row]) |
    throw (IO.userError "auth problems")
  unless msg.contains "username" && orphan.text "action" == "delete" &&
      email.text "to" == "//host/:email" && !(ConfigAuth.check (.arr [.null])).isOk &&
      !(ConfigAuth.moves (.str "bad")).isOk do
    throw (IO.userError "auth repair selection")

def configSave : IO Unit := do
  let req := fun a b same empty => Json.arr [a,b,.bool same,.bool empty]
  unless (← request "config.save" (req .null .null false true)) == .str "skip" &&
      (← request "config.save" (req .null .null false false)) == .str "create" &&
      (← request "config.save" (req (.bool true) (.bool true) true false)) == .str "write" &&
      (← request "config.save" (req (.bool true) (.bool true) true true)) == .str "delete" &&
      !(ConfigSave.plan (req .null (.bool true) true false)).isOk &&
      !(ConfigSave.plan (req (.bool false) .null false false)).isOk &&
      !(ConfigSave.plan (req .null (.str "0") false false)).isOk do
    throw (IO.userError "configuration save guard")

def configDefinition : IO Unit := do
  let row := Json.arr [.str "k",.str "j",.null,.bool false,.bool true,
    .arr [.str "boolean",.str "array",.arr [.str "literal",.str "red"],.arr [.str "literal",.str "blue"]]]
  let output ← request "config.definition" (.arr [.str "examples",.arr [row]])
  let usage := "--no-k|-j|--k <red|blue>"
  unless output == .arr [.arr [
      .str "Boolean, \"red\", or \"blue\" (can be set multiple times)", .str "<k>",
      .str (usage ++ " [" ++ usage ++ " ...]")]] &&
      !(ConfigDefinition.plan (.arr [.str "validate",.arr [.str "k",.bool true,.arr [],.arr []]])).isOk &&
      !(ConfigDefinition.plan (.arr [.str "examples",.arr [.str "bad"]])).isOk do
    throw (IO.userError "definition shape or usage")

def configHelp : IO Unit := do
  let basic := Json.arr [.str "80",.str "dry",.str "false",.str "Boolean",.str "preview",.null,.null,.bool true]
  unless (← request "config.help" basic) == .str "#### `dry`\n\n* Default: false\n* Type: Boolean\n\npreview\n\n" &&
      ConfigHelp.wrap 5 "😀😀 x y" == "😀😀 x\ny" &&
      ConfigHelp.format 4 "```js\n\nlong   words\n\n```\n\naaaaa b" == "```js\n\nlong   words\n\n```\n\naaaaa\nb" &&
      ConfigHelp.format 4 "```\n\nlong   words\n\n```\n\naaaaa b" == "```\n\nlong\nwords\n\n```\n\naaaaa\nb" &&
      !(ConfigHelp.plan .null).isOk do
    throw (IO.userError "config markdown")

def configCatalog : IO Unit := do
  let host := Json.arr [.bool true,.bool false,.bool true,.bool true,.str "/gyp",
    .obj [("LOCALAPPDATA",.str "C:\\Local"),("NODE_ENV",.str "production")]]
  let .arr [defaults,shorts,.arr auth,.arr proxy] ← request "config.catalog" host |
    throw (IO.userError "catalogue shape")
  unless defaults.fields.length == 191 && defaults.text "cache" == "C:\\Local/npm-cache" &&
      defaults.get "omit" == .arr [.str "dev"] && defaults.get "progress" == .bool true &&
      shorts.get "ws" == .arr [.str "--workspaces"] && auth.length == 7 && proxy.length == 4 &&
      !(ConfigCatalog.plan (.arr [])).isOk do
    throw (IO.userError "catalogue defaults and shorthands")

def configProjection : IO Unit := do
  let values := Json.arr [.str "exclude",.arr [.str " @scope/p ,b",.str "b,a,,,"]]
  unless (← request "config.projection" values) == .arr [.str "@scope/p",.str "b",.str "a"] &&
      ConfigProjection.camel "a--b-5-C" == "a-B-5-C" &&
      ConfigProjection.registry "@x:Registry" && !ConfigProjection.registry "@x\n:registry" &&
      ConfigProjection.certificates "\r\n cert\r\n-----END CERTIFICATE-----\n" ==
        ["cert\n-----END CERTIFICATE-----"] &&
      !(ConfigProjection.plan (.arr [.str "keys",.arr [.bool true]])).isOk do
    throw (IO.userError "config projection keys and values")

def configSelection : IO Unit := do
  let switches ← request "config.selection" .null
  let pair := ((switches.get "save").get "save-peer").items
  unless pair == [
      .arr [.arr [.arr [.str "peer",.bool false],.arr [.str "peerOptional",.str "optional"]],.null],
      .arr [.arr [.arr [.str "peerOptional",.null],.arr [.str "optional",.str "peerOptional"]],.str "peer"]] &&
      (switches.get "filters").items.length == 4 &&
      !(ConfigSelection.plan (.arr [])).isOk do
    throw (IO.userError "save type toggle table")
  let effects := switches.get "effects"
  let globalPlan := (effects.get "global").items
  let locks := (effects.get "package-lock").items
  unless effects.fields.length == 17 && globalPlan.length == 2 &&
      (effects.get "location").items == globalPlan ++ [
        .arr [.arr [.str "input",.str "location",.str "global"],
              .arr [.arr [.str "flat", .str "global", .bool true]], .arr []]] &&
      locks.length == 2 && (effects.get "package-lock-only").items == locks &&
      effects.get "save-exact" == .arr [
        .arr [.null,.arr [.arr [.str "delegate",.str "save-prefix"]],.arr []]] &&
      (effects.get? "save-dev").isNone do
    throw (IO.userError "config selection handler order")

def configAgent : IO Unit := do
  let host : List Json := [.str "v1",.str "linux",.str "x64",.str "github actions",.bool true,
    .str "github.com",.str " github-hosted ",.bool false]
  let req := fun v => Json.arr ([.str " {NPM-version} {node-VERSION} {ci} {workspaces} ",v] ++ host)
  unless (← request "config.agent" (req (.str "{arch}"))) ==
        .str "x64 v1 ci/github-actions/dotcom-hosted false" &&
      (← request "config.agent" (req (.str "$&"))) ==
        .arr [.str "ci/github-actions/dotcom-hosted",.bool false] &&
      !(ConfigAgent.plan .null).isOk do
    throw (IO.userError "agent substitutions")
  let render := fun version => Json.arr ([.str "render", .str "a{Npm-version}b{npm-version}c", version] ++ host)
  unless (← request "config.agent" (render (.str "$&"))) == .str "a{Npm-version}b{npm-version}c" &&
      (← request "config.agent" (render (.str "$'"))) == .str "ab{npm-version}cbcc" &&
      (← request "config.agent" (render (.str "{arch}/$$"))) == .str "ax64/$bx64/$c" &&
      !(ConfigAgent.plan (render .null)).isOk && !(ConfigAgent.plan (render (.bool true))).isOk do
    throw (IO.userError "typed agent protocol and replacement values")

def configAuthError : IO Unit := do
  let fields := Json.arr [.arr [.str "a",.str "user"],.arr [.str "b",.str "c",.str "project"]]
  let .str msg ← request "config.authError" fields | throw (IO.userError "auth error")
  unless msg.contains "`a` is not allowed in user config, `b` must be renamed to `c` in project config" &&
      !(ConfigAuthError.plan (.arr [.arr []])).isOk do
    throw (IO.userError "auth error fields")

def arbCanonical : IO Unit := do
  let a := Json.arr [.str "array",.arr [.null,.str "null",.str "true"]]
  let o := Json.arr [.str "object",.arr [.arr [.str "z",a],.arr [.str "x",.null]]]
  unless (← request "arb.canonical" o) == .str "{\"x\":undefined,\"z\":[,null,true]}" &&
      (← request "arb.canonical" .null) == .null &&
      (← request "arb.canonicalHash" (.str "null")) == .str "sha512-BPj/JoJgSGLkBb+I3hAu13EKxFwSBZV2JeTuPl9aIkHkU2FKzEUTRbkbr8iPOIBAGcdJJERZVnTpToz0vlOBfw==" &&
      (ArbCanonical.property (.arr [.arr [.num 65536],.str "bad"])).isNone &&
      !(ArbCanonical.stringify (.arr [.str "object",.arr [.null]])).isOk do
    throw (IO.userError "Arborist canonical values")

def arbSelectors : IO Unit := do
  let key ← request "arb.selectors" (.arr [.str "key",.str "@vnpm/test@~1"])
  let info := key.items[1]?.getD Json.null
  let bad := Json.obj [("foo",.obj [("dependencies",.obj [("p",.bool false)])])]
  let value ← request "arb.selectors" (.arr [.str "rules",bad])
  unless info.get "name" == .str "@vnpm/test" && info.get "range" == .str "~1" &&
      value.items[1]? == some (.str "EEXTENSIONDELETE") &&
      (value.items[3]?.getD Json.null).get "name" == .str "p" &&
      ArbSelectors.ranges .null (.str "bad") &&
      !ArbSelectors.ranges (.str "*") (.str "bad") &&
      !(ArbSelectors.plan (.arr [.str "rules"])).isOk do
    throw (IO.userError "Arborist rule validation")

def arbMatch : IO Unit := do
  let read := fun (probe : Bool) (v : String) => request "arb.match" (.arr [.bool probe,.arr [
    .arr [.str "lib@^1",.str "lib",.str "^1"],.arr [.str "lib",.str "lib",.null]],.str "lib",.str v])
  unless (← read true "1.2.3") == .bool true &&
      (← read false "2.0.0") == .arr [.bool true,.str "1"] &&
      (← read false "1.0.0").items[1]? == some (.str "EEXTENSIONCONFLICT") &&
      !(ArbMatch.plan (.arr [.bool false,.arr [.null],.str "lib",.str "1"])).isOk do
    throw (IO.userError "Arborist extension match")

def arbApply : IO Unit := do
  let deps := Json.obj [("dependencies",.obj [("p",.num 1)])]
  let add := fun (pkg ext : Json) => request "arb.apply" (.arr [.str "a",pkg,ext])
  let missing := Json.obj [("peerDependenciesMeta",.obj [("p",.obj [])])]
  let success ← add (.obj []) deps
  unless (success.items[1]?.getD Json.null).get "pkg" == deps &&
      (← add deps deps).items[1]? == some (.str "EEXTENSIONDUPDEP") &&
      (← add deps missing).items[1]? == some (.str "EEXTENSIONORPHANMETA") &&
      !(ArbApply.apply "key" deps (.obj [("foo",.obj [])])).isOk do
    throw (IO.userError "Arborist extension application")

def arbHash : IO Unit := do
  let data := ByteArray.mk #[0,1,255,127]
  let .ok result ← Runtime.ApiWire.dispatch "arb.hashFile" (.str "mjs") data |
    throw (IO.userError "extension hash frame")
  let measured ← Runtime.measure .sha512 ("npm-extension:v1:mjs\n".toUTF8 ++ data)
  unless result.metadata == .str measured.render && result.body.isEmpty &&
      !(← Runtime.ApiWire.dispatch "arb.hashFile" .null data).isOk do
    throw (IO.userError "extension hash payload")

def arbDiscovery : IO Unit := do
  let select := fun file flags => ArbDiscovery.plan
    (.arr [.str "/repo",.str "/repo",.str file,.arr flags])
  let .ok found := select "" [.bool false,.bool true] | throw (IO.userError "automatic cjs")
  unless found == .arr [.str "/repo/.npm-extension.cjs",.str "cjs"] &&
      !(select "" [.bool true,.bool true]).isOk &&
      !(select "x.cjs" [.bool false]).isOk && !(select "../x.mjs" [.bool true]).isOk &&
      (select "custom/../file.mjs" [.bool true]).isOk && !(select "" [.bool true]).isOk do
    throw (IO.userError "NpmExtension discovery")

def arbLoader : IO Unit := do
  let source := Json.arr [.str "/",.str "/a.mjs",.str "mjs",.str "sha512-data"]
  let req := fun digest => Json.arr [.str "load",source,source,.str digest]
  unless (← request "arb.loader" (req "sha512-data")) == .arr [.str "module",.str "?h=sha512-data"] &&
      !(ArbLoader.plan (req "changed")).isOk &&
      !(ArbLoader.plan (.arr [.str "export",.bool false,.bool true])).isOk &&
      (← request "arb.loader" (.arr [.str "export",.null,.bool true])) == .bool false do
    throw (IO.userError "extension loader")

def arbTransform : IO Unit := do
  let test := fun names fields => Json.arr [.str "check",.str "p",.str "1",.arr names,fields]
  let valid := Json.obj [("peerDependenciesMeta",.obj [("a",.obj [])]),
    ("dependencies",.obj [("x",.str "")])]
  let invalid := Json.obj [("dependencies",.obj [("x",.null)])]
  let .error issue := ArbTransform.plan (test [.str "bin"] invalid) |
    throw (IO.userError "unsupported field")
  unless issue.code == "ENPMEXTENSIONFIELD" && !(ArbTransform.plan (test [] invalid)).isOk &&
      (← request "arb.transform" (test [] valid)) ==
        .arr [.str "dependencies",.str "peerDependenciesMeta"] &&
      !(ArbTransform.plan (.arr [.str "promise",.str "p",.str "1"])).isOk do
    throw (IO.userError "NpmExtension return values")

def arbChanges : IO Unit := do
  let data := Json.obj [("dependencies",.obj [
    ("z",.bool false),("a",.bool false),("q",.bool true)])]
  let run := fun changes => request "arb.changes" (.arr [.str "changes",changes])
  let changes ← run data
  unless changes.get "dependencies" == .arr [.str "a",.str "z"] &&
      changes.get "extensionPoint" == .str "transformManifest" &&
      (← run (.obj [])) == .null && ArbChanges.identity "src" "p" "1" == "src:p@1" &&
      !(ArbChanges.plan (.arr [.str "changes",.obj [("unknown",.obj [])]])).isOk do
    throw (IO.userError "NpmExtension change record")

def arbPaths : IO Unit := do
  let found ← request "arb.paths" (.arr [.str "version",.str "other",.str "a-1.0.0.tgz",
    .str "/repo/@p%2Fa/-/a-1.0.0.tgz"])
  unless found == .obj [("name",.str "@p/a"),("version",.str "1.0.0")] &&
      (← request "arb.paths" (.arr [.str "relative",.str "/p/lib",.str "/p/a\\b"])) ==
        .str "../a/b" &&
      (← request "arb.retire" (.arr [.str "/path/to/some",.str "thing",.str "/path/to/some/thing"])) ==
        .str "/path/to/some/.thing-4GeEMv8c" &&
      !(ArbPaths.plan (.arr [.str "relative",.null,.str ""])).isOk do
    throw (IO.userError "Arborist paths")

def arbCaseMap : IO Unit := do
  let .arr [.str form,.arr units] ← request "arb.caseMap" .null |
    throw (IO.userError "case table response")
  unless form == "NFKD" && units.length == 102 &&
      units.contains (.num 64) && !units.contains (.num 65) && !units.contains (.num 90) &&
      units.contains (.num 91) && units.contains (.num 127) && !units.contains (.num 128) &&
      !(ArbCaseMap.plan (.bool false)).isOk do
    throw (IO.userError "case table bounds")

def arbDebug : IO Unit := do
  unless ArbDebug.enabled "" "foo,arborist-x" "" "" false &&
      !ArbDebug.enabled "0" "arborist" "@npmcli/arborist" "test" true &&
      (← request "arb.debug" (.arr [.str "log",.str "1",.str "abc",.str "x\ny",.bool false])) ==
        .str "1 abc x\n1 abc y" && !(ArbDebug.plan .null).isOk do
    throw (IO.userError "Arborist debug")

def arbInventory : IO Unit := do
  let rules ← request "arb.inventory" .null
  unless (rules.get "columns").items.length == 5 &&
      (rules.get "remove") == .arr [.arr [.str "defined"], .arr [.str "package"]] &&
      (rules.get "actions") == .arr [.arr [.str "insert", .str "insert"],
        .arr [.str "replace", .str "keep"]] &&
      Graph.Inventory.license (.obj [("licenses",.arr []),("licences",.arr [.str "BSD"])]) == none &&
      !(ArbInventory.plan (.bool true)).isOk do
    throw (IO.userError "Arborist inventory")

def arbPure : IO Unit := do
  let .ok (.str "y") := ArbPure.dispatch "arb.paths" (.arr [.str "relative",.str "/x",.str "/x/y"])
    | throw (IO.userError "Arborist pure operation")
  for method in ["config.discover","exec.lookup","arb.retire","arb.canonicalHash","unknown"] do
    let .error e := ArbPure.dispatch method .null
      | throw (IO.userError "Unexpected operation in the synchronous channel")
    unless e.code == "EAPIMETHOD" do throw (IO.userError "Unexpected method error")

def execPure : IO Unit := do
  let input := Json.obj [("heap",.str "4096"),("registry",.str "https://example.invalid////")]
  let ordinary ← request "arborist.prepare" input
  let fromSession ← request "exec.options" input
  unless ordinary == fromSession && ordinary.items.head? == some (.str "https://example.invalid/") do
    throw (IO.userError "Exec tree options")
  let .error bad := ExecPure.dispatch "exec.options" .null | throw (IO.userError "Expected heap check")
  unless bad.code == "EAPIPROTOCOL" do throw (IO.userError "Exec tree option protocol")
  let .ok (.bool true) := ExecPure.dispatch "exec.required" (.arr [.bool true,.bool false,.bool false])
    | throw (IO.userError "Exec direct policy")
  for method in ["exec.manifest","arb.paths","exec.lockStart","exec.prepare"] do
    let .error e := ExecPure.dispatch method .null | throw (IO.userError "unexpected exec operation")
    unless e.code == "EAPIMETHOD" do throw (IO.userError "unexpected operation error")

def arbSpec : IO Unit := do
  let req := Json.arr [.str "parse",.str "/p",.str "/home",.str "/p",.str "@s/x@npm:a@2"]
  let response ← request "arb.spec" req
  let fields := response.items.headD .null
  unless fields.get "type" == .str "alias" && fields.get "escapedName" == .str "@s%2fx" &&
      (fields.get "subSpec").get "name" == .str "a" && ! (ArbSpec.plan .null).isOk do
    throw (IO.userError "Arborist package arguments")
  let .error err := ArbSpec.plan (.arr [.str "name", .str "", .str "p"])
    | throw (IO.userError "expected invalid package name")
  unless err.code == "EINVALIDPACKAGENAME" do throw (IO.userError "Arborist error code")

def arbLockSpec : IO Unit := do
  let ctx : Package.Spec.Context := ⟨"/x","/home"⟩
  let lock := Json.obj [("version",.str "2.0.0"),("from",.str "^2"),("resolved",.str "bad source")]
  let some s := Lockfile.Legacy.spec? ctx (some "p") lock
    | throw (IO.userError "expected a valid legacy spec")
  let instructions ← request "arb.lockSpec" .null
  unless s.type == "version" && s.request.raw == "p@2.0.0" &&
      instructions.items.getLast? == some (.str "version") &&
      !(ArbLockSpec.plan (.arr [])).isOk do
    throw (IO.userError "legacy lock fallback")

def arbResolution : IO Unit := do
  let cmd := fun v => Json.arr [.str "base",.bool v,.bool true,.str "file",.str "/x/y.tgz"]
  let parent ← request "arb.resolution" (cmd false)
  let source ← request "arb.resolution" (cmd true)
  unless parent == .str "/x" && source == .arr [.str "sourceReference",.str "root",.str "realpath"] &&
      Lockfile.Legacy.fileValue "/a/p.tgz" (some "/a/b") == "file:../p.tgz" &&
      !(ArbResolution.plan (.arr [])).isOk do
    throw (IO.userError "Arborist resolved path")

def arbAge : IO Unit := do
  let route ← request "arb.age" (.arr [.str "route",.bool true,.bool true])
  let nested ← request "arb.age" (.arr [.str "check",.str "@n/p2",.str "@{a,n}/{p,q}{1..3}"])
  let exempt := Registry.ReleasePolicy.exempt
  unless route == .arr [.str "subSpec",.str "name"] && nested == .bool true &&
      exempt "p" ["[[:alpha:]]"] && exempt "😀" ["??"] && !exempt "😀" ["?"] &&
      !exempt "p" ["[!]","[^]","p/**","*/**","[z-a]"] && !exempt "p1" ["p{1..100001}"] &&
      exempt "p04" ["p{08..02..2}"] && exempt "@org/p" ["@org/q/../p"] &&
      !exempt "@org/p" ["@org/./p"] && !exempt "a" ["!q","[!a]","!(a)"] &&
      !(ArbAge.plan (.arr [.str "check",.str "x",.null])).isOk do
    throw (IO.userError "Registry age exclusions")

def arbValidity : IO Unit := do
  let check := fun args => request "arb.validity" (.arr args)
  unless (← check [.str "version",.str "01.02.03",.str "^1.0.0"]) == .bool true &&
      (← check [.str "link",.bool true,.bool true,.bool true]) == .str "paths" &&
      (← check [.str "paths",.str "/app",.str "q/../lib",.str "/app/lib"]) == .bool true &&
      (← check [.str "file",.str "file:\\p.tgz",.str "/p.tgz"]) == .bool true &&
      (← check [.str "locked",.str "main",.str "next"]) == .bool false &&
      (← check [.str "repo",.bool false,.bool false]) ==
        .arr (["dependencies","optionalDependencies","devDependencies","peerDependencies"].map Json.str) &&
      !(ArbValidity.plan .null).isOk do
    throw (IO.userError "Arborist validity rules")

def arbIdentity : IO Unit := do
  let row := fun name root peer alias => Json.arr [.str name,.bool root,.bool peer,.bool alias]
  let claims := [row "peer" false true false,row "shadowed" false false false,
    row "target" false true true,row "root" true false false,row "target" false false true]
  let chosen ← request "arb.identity" (.arr [.str "names", .arr claims])
  unless chosen == .arr [.str "root",.str "target"] &&
      (← request "arb.identity" (.arr [.str "names", .arr []])) == .null &&
      !(ArbIdentity.plan (.arr [.str "names",.arr [.null]])).isOk do
    throw (IO.userError "Arborist trusted registry names")

def arbRegistry : IO Unit := do
  let atHost := fun host path secrets => Json.arr [.str "https",.str host,.str path,.bool secrets]
  let reg := atHost "mirror" "/npm/a" false
  let old := atHost "upstream" "/npm/b" false
  let src := fun secrets => atHost "upstream" "/npm/b/p.tgz" secrets
  let rewrite := fun arg => request "arb.registry" (.arr [.str "rewrite",arg,reg,.str "",old])
  let allowed := fun arg rs => request "arb.registry" (.arr [.str "allowed",arg,.arr rs])
  let remote := atHost "mirror" "/npm/a/p.tgz" false
  unless (← rewrite (src false)) == .str "/npm/a/p.tgz" &&
      (← rewrite (src true)) == .null && (← allowed remote [reg,reg]) == .bool true &&
      (← allowed remote [reg,old]) == .bool false &&
      (← allowed (atHost "mirror" "/npm/abc" false) [reg]) == .bool false &&
      !(ArbRegistry.plan (.arr [.str "key", .null])).isOk do
    throw (IO.userError "Arborist registry origins")

def arbPatches : IO Unit := do
  let choose := fun (specs : List String) => request "arb.patches" (.arr [.str "choose",.str "p",.str "1.2.3",
    .arr (specs.map Json.str)])
  unless (← choose ["*", "^1", "~1.2"]) == .num 2 &&
      (← choose ["*", "1.2.3", "~1.2"]) == .num 1 &&
      (← choose ["^2"]) == .null &&
      (← request "arb.patches" (.arr [.str "parse",.str "@s/p@^1"])) ==
        .obj [("name",.str "@s/p"),("spec",.str "^1")] do
    throw (IO.userError "Patch selector identity")
  let .error conflict := ArbPatches.plan (.arr [.str "choose",.str "p",.str "1.2.3",
    .arr [.str ">=1.1 <2",.str ">=1 <1.4"]])
    | throw (IO.userError "Ambiguous patch selectors accepted")
  let .error invalid := ArbPatches.plan (.arr [.str "path",.str "/app",.str "../p.patch"])
    | throw (IO.userError "Patch outside project")
  unless conflict.code == "EPATCHAMBIGUOUS" && invalid.code == "EPATCHUNSAFE" do
    throw (IO.userError "Arborist patch diagnostics")

def arbPatchFile : IO Unit := do
  let text := "--- a/lib/f\n+++ b/lib/f\n@@ -1 +1 @@\n-old\n+new\n"
  let .arr [file] ← request "arb.patchFile" (.arr [.str "parse", .str text])
    | throw (IO.userError "Structured patch")
  unless (← request "arb.patchFile" (.arr [.str "inspect",file])) ==
      .arr [.str "modify",.arr [.str "lib",.str "f"]] &&
      (← request "arb.patchFile" (.arr [.str "apply",file,.str "old\n"])) == .str "new\n" do
    throw (IO.userError "Patch file update")
  let .error mismatch := ArbPatchFile.plan (.arr [.str "apply",file,.str "drift\n"])
    | throw (IO.userError "Patch accepted context drift")
  let path := Json.arr [Json.str "/dev/null",.str "b/../outside",.arr []]
  let .error unsafePath := ArbPatchFile.plan (.arr [.str "apply",path,.null])
    | throw (IO.userError "Patch target was not rechecked")
  unless mismatch.code == "EPATCHFAILED" && unsafePath.code == "EPATCHUNSAFE" do
    throw (IO.userError "Patch file diagnostics")
  let delete := ArbPatchFile.encodeFile {prior := "a/file", next := "/dev/null"}
  unless (← request "arb.patchFile" (.arr [.str "apply",delete,.str ""])) == .null do
    throw (IO.userError "Patch file delete")

def arbNesting : IO Unit := do
  let keys ← request "arb.nesting" .null
  unless keys == .arr [.arr [.str "isProjectRoot",.bool true],.arr [.str "resolveParent",.bool false],
      .arr [.str "globalTop",.bool true],.arr [.str "peer",.bool false]] do
    throw (IO.userError "Nesting checks out of order")
  for root in [true,false] do
    for parent in [true,false] do
      for globalTop in [true,false] do
        for peer in [true,false] do
          let fits := Resolver.Nesting.accepts fun
            | .project => root
            | .parent => parent
            | .globalTop => globalTop
            | .peer => peer
          unless fits == (root || !parent || globalTop || !peer) do
            throw (IO.userError "Peer nesting boundary")
  let .error bad := ArbNesting.plan (.arr []) | throw (IO.userError "Invalid nesting protocol")
  unless bad.code == "EAPIPROTOCOL" do throw (IO.userError "Nesting error")

def arbGather : IO Unit := do
  unless ArbGather.wave 2 [2,3,1,3,4] == some [3,4] &&
      ArbGather.wave 2 [4] == none && ArbGather.wave 4 [1,2,2,4] == some [] do
    throw (IO.userError "Discovery wave skipped or repeated an identity")
  unless ArbGather.prune [1,2,3] [(1,0),(2,1)] == some [3] &&
      ArbGather.prune [1,2,3] [(1,2)] == none && ArbGather.prune [1,2] [(2,0),(1,2)] == none &&
      ArbGather.prune [] [] == some [] && ArbGather.prune [1,3] [] == some [1,3] do
    throw (IO.userError "External incoming dependencies")
  let scan ← request "arb.gather" (.arr [.str "prune",ArbGather.indices [1,2],
    .arr [ArbGather.indices [1,0]]])
  unless scan == .arr [.bool true,ArbGather.indices [2]] &&
      !(ArbGather.again [1] []) && !(ArbGather.again [2,3] [2,3]) do
    throw (IO.userError "Dependency rescan")

def arbOptional : IO Unit := do
  let encoded ← request "arb.optional" .null
  unless encoded == .obj [("ascend",.arr [.bool true,.bool false]),
      ("incoming",.arr [.arr [.bool true,.bool false],.null])] do
    throw (IO.userError "Optional dependencies must stop at the seed boundary")
  let .error bad := ArbOptional.plan (.str "untrusted")
    | throw (IO.userError "Malformed optional-set call")
  unless bad.code == "EAPIPROTOCOL" do throw (IO.userError "Optional-set rejection")
  for seed in [true,false] do
    for inert in [true,false] do
      unless Resolver.Optional.active seed inert == !(seed || inert) do
        throw (IO.userError "Optional dependency live user")

def arbPeerSets : IO Unit := do
  for valid in [true,false] do
    for peer in [true,false] do
      for isTop in [true,false] do
        let step := Resolver.PeerGroup.entry valid peer
        unless step.accepts isTop == (valid && (!peer || isTop)) &&
            Resolver.PeerGroup.follow valid peer == (valid && peer) do
          throw (IO.userError "Peer entry and traversal policy")
  let probe := fun (id : Json) => request "arb.peerSets" (.arr [id, ArbGather.indices [1,3,5]])
  unless (← probe (.num 3)) == .bool true && (← probe (.num 2)) == .bool false &&
      (← probe (.num 0)) == .bool false do throw (IO.userError "Unrelated peer entry")
  let .error er := ArbPeerSets.plan (.arr [.num 1, ArbGather.indices [2,1]])
    | throw (IO.userError "Unordered peer group")
  unless er.code == "EAPIPROTOCOL" do throw (IO.userError "Invalid peer group diagnostic")

def arbFlags : IO Unit := do
  let rules ← request "arb.flags" .null
  unless (rules.get "link").items == ["dev","optional","devOptional","peer","extraneous"].map Json.str &&
      (rules.get "edge").items.length == 5 do
    throw (IO.userError "Dependency flag order")
  let masks : List Graph.Flags := [Graph.Flags.initial,{}, {dev := true}, {optional := true},
    {devOptional := true}, {peer := true}, {extraneous := true}]
  for src in masks do
    for dst in masks do
      for kind in [Graph.Kind.prod,.dev,.optional,.peer,.peerOptional,.workspace] do
        for b in ArbFlags.edgeOrder do
          unless ArbFlags.resulting src dst (ArbFlags.role kind) b ==
              b.get (dst.meet (src.through kind)) do
            throw (IO.userError "Arborist dependency flags")
  let .error er := ArbFlags.plan (.arr []) | throw (IO.userError "Invalid flags request")
  unless er.code == "EAPIPROTOCOL" do throw (IO.userError "Flag rule rejection")

def arbOverrides : IO Unit := do
  let policy ← request "arb.overrides" (.arr [.str "policy"])
  for bits in [:8] do
    let read := fun (keys : List String) (k : String) => bits.testBit (keys.idxOf k)
    let expected := bits.testBit 0 && (bits.testBit 1 || bits.testBit 2)
    unless ArbDecision.follow (read ["sameName","selector","value"]) (policy.get "node") ==
        .bool expected do throw (IO.userError "Override node match")
    let input := if !bits.testBit 0 then Json.bool false else if bits.testBit 1 then .bool true
      else if bits.testBit 2 then .str "rawSpec" else .str "spec"
    unless ArbDecision.follow (read ["sameName","wildcard","raw"]) (policy.get "edge") == input do
      throw (IO.userError "Override edge match")
  for bits in [:32] do
    let read := fun (k : String) =>
      bits.testBit (["alias","git","hasRange","range","version"].idxOf k)
    let target := if read "git" then (if read "hasRange" then Json.str "gitRange" else .bool false)
      else if read "version" || read "range" then .str "fetchSpec" else .bool true
    let source := if read "alias" then Json.str "subSpec" else target
    unless ArbDecision.follow read (policy.get "source") == source &&
        ArbDecision.follow read (policy.get "target") == target do
      throw (IO.userError "Override source and alias target")
  let .error bad := ArbOverrides.plan (.arr [.str "policy",.null]) |
    throw (IO.userError "Unexpected override policy argument")
  unless bad.code == "EAPIPROTOCOL" do throw (IO.userError "Override policy diagnostic")
  let visible ← request "arb.overrides" (.arr [.str "visible",.arr
    [.arr [.num 0,.num 1],.arr [.num 1,.num 1],.arr [.num 0,.num 2],.arr [.num 2,.num 2]]])
  unless visible == .arr [.num 0,.num 2] do throw (IO.userError "Override map visibility")
  unless (← request "arb.overrides" (.arr [.str "select",.bool true,.bool true,.bool false])) ==
      .str "second" do throw (IO.userError "Equal contexts must choose the second object")
  unless (← request "arb.overrides" (.arr [.str "conflict",.str "range",.str "^1",.str "version",
      .str "2.0.0"])) == .bool true do throw (IO.userError "Disjoint overrides")
  let .error er := ArbOverrides.intersection "1" "foo" |
    throw (IO.userError "Bad comparator accepted")
  unless er.name == "TypeError" && er.message == "Invalid comparator: foo" do
    throw (IO.userError "Override diagnostic")
  let .error invalid := ArbOverrides.plan (.arr [.str "visible",.arr [.null]]) |
    throw (IO.userError "Malformed override input")
  unless invalid.code == "EAPIPROTOCOL" do throw (IO.userError "Override input diagnostic")

def arbEdge : IO Unit := do
  let rules ← request "arb.edge" .null
  unless (rules.get "types").items == ["prod","dev","optional","peer","peerOptional","workspace"].map Json.str &&
      (rules.get "errors").items == ["DETACHED","MISSING","PEER LOCAL","INVALID"].map Json.str do
    throw (IO.userError "Edge type order")
  for bits in [:128] do
    let read := fun (key : String) =>
      bits.testBit (["sameName","attached","overridden","bundled","effective","original","excluded"].idxOf key)
    let result := ArbDecision.follow read (rules.get "check")
    let yes := match result with
      | .str field => read field
      | .bool valid => valid
      | _ => false
    let expected := read "sameName" && read "attached" &&
      (if !read "overridden" then read "effective" else if read "bundled" then read "original"
       else read "effective" || (read "original" && !read "excluded"))
    unless yes == expected do throw (IO.userError "Edge decision")
  unless ArbDecision.follow (· == "optional") (rules.get "error") == .null &&
      ArbDecision.follow (fun _ => false) (rules.get "init") == .str "must provide string spec" do
    throw (IO.userError "Edge absence and constructor errors")
  let fields := ["devDependencies", "optionalDependencies", "dependencies", "peerDependencies"]
  for bits in [:16] do
    let selects := fun (keys : List String) (key : String) => bits.testBit (keys.idxOf key)
    let action := if bits % 8 != 7 then "raw" else if bits.testBit 3 then "reference" else "literal"
    unless ArbDecision.follow (selects ["present","concrete","sameName","dollar"])
        (rules.get "spec") == .str action do
      throw (IO.userError "Edge override guards")
    let primary := if bits.testBit 0 then "source" else "root"
    let read := selects ["virtual","source","root","local"]
    let expected := if read primary then Json.str primary else if read "local" then .str "local" else .null
    unless ArbDecision.follow read (rules.get "binding") == expected do
      throw (IO.userError "Edge override source and fallback")
    let field := (fields.find? (selects fields)).map Json.str
    unless ArbDecision.follow (selects fields) (rules.get "probe") == field.getD .null do
      throw (IO.userError "Edge override field priority")
  let .error er := ArbEdge.plan (.obj []) | throw (IO.userError "Non-null edge request")
  unless er.code == "EAPIPROTOCOL" do throw (IO.userError "Malformed edge plan")

def arbPrintable : IO Unit := do
  let fields ← request "arb.printable" .null
  unless (fields.get "fields").items.length == 25 &&
      ArbDecision.follow (fun _ => true) (fields.get "kind") == .str "link" do
    throw (IO.userError "Printable fields")
  for out in [false,true] do
    let shown ← request "arb.printable" (.arr [.bool out,.str "dev",.str "x",.str "1",
      .null,.str "2",.str "path",.str "INVALID",.bool true])
    let expected := if out then "{ dev x@1 overridden:2 -> path INVALID peerConflicted }"
      else "{ \"\" dev x@1 INVALID peerConflicted }"
    unless shown == .str expected do throw (IO.userError "Edge layout")
  let .error er := ArbPrintable.plan (.arr [.bool true,.str "",.str "",.str "",
    .num 1,.null,.null,.null,.bool false]) | throw (IO.userError "Malformed printable edge")
  unless er.code == "EAPIPROTOCOL" do throw (IO.userError "Printable protocol diagnostic")

def arbTreeCheck : IO Unit := do
  let rules ← request "arb.treeCheck" .null
  for mask in [:128] do
    let fields := ["duplicate","foreignRoot","nonempty","absent","development","collision","mismatched"]
    let read := fun k => mask.testBit (fields.idxOf k)
    let result := ArbDecision.follow read (rules.get "test")
    unless result == ((fields.find? read).map Json.str).getD .null do
      throw (IO.userError "Tree check failure order")
  unless ArbDecision.follow (fun _ => true) (rules.get "enter") == .bool false &&
      ArbDecision.follow (fun _ => false) (rules.get "dangling") == .bool true do
    throw (IO.userError "Tree check visit or inventory decision")
  let .error er := ArbTreeCheck.plan (.arr []) | throw (IO.userError "Tree check protocol accepted array")
  unless er.code == "EAPIPROTOCOL" do throw (IO.userError "Tree check rejection")

def arbYarn : IO Unit := do
  let rules ← request "arb.yarn" .null
  unless (rules.get "matched").text "new" == "append" &&
      (rules.get "initial").text "same" == "adopt" do throw (IO.userError "Yarn alias rules")
  let read ← request "arb.yarn" (.arr [.str "scan",.str "x:\n  resolved url#commit\r\nbad"])
  unless read.items[1]? == some (.arr [.str "field",.str "resolved url#commit",
      .arr [.str "resolved",.str "url"],.num 3,.num 2,.str "  resolved url#commit\r\n"]) &&
      (read.items[2]?.map (·.items.head?)) == some (some (.str "invalid")) do
    throw (IO.userError "Yarn partial line evidence")
  let entry ← request "arb.yarn" (.arr [.str "entry",.arr [.str "@a/b@*"],.arr
    [.arr [.str "integrity",.str "example"],.arr [.str "dependencies",.arr []]]])
  unless entry == .str "\"@a/b@*\":\n  integrity example" do throw (IO.userError "Yarn entry layout")
  let .error e := ArbYarn.plan (.arr [.str "file",.arr [.null]]) |
    throw (IO.userError "Malformed Yarn file")
  unless e.code == "EAPIPROTOCOL" do throw (IO.userError "Yarn protocol error")

def arbLockMeta : IO Unit := do
  let rules ← request "arb.lockMeta" .null
  unless rules.get "keep" == .arr [.bool true,.bool false] &&
      (rules.get "package").items.contains (.arr [.str "_integrity",.str "integrity"]) &&
      rules.get "extra" == .arr [.str "extraneous"] do
    throw (IO.userError "Lock metadata fields")
  let scopedFolder ← request "arb.lockMeta" (.arr [.str "folder",.str "@lib",.str "n"])
  unless scopedFolder == .str "@lib/n" do throw (IO.userError "Lock scoped name")
  let source ← request "arb.lockMeta" (.arr [.str "source",.bool true,.str "http://registry.yarnpkg.com/a"])
  unless source == .arr [.bool true,.str "https://registry.npmjs.org/a"] do
    throw (IO.userError "Yarn source normalization")
  let pin ← request "arb.lockMeta" (.arr [.str "pin",.str "n",.str "2.0.0",.str "url",
    .arr [.str "n",.str "1.0.0"]])
  unless pin == .str "npm:n@1.0.0" do throw (IO.userError "Alias for mismatched version")
  let .error e := ArbLockMeta.plan (.arr [.str "pin",.str "n",.str "2.0.0",.str "url",.arr []]) |
    throw (IO.userError "Malformed tarball descriptor")
  unless e.code == "EAPIPROTOCOL" do throw (IO.userError "Lock metadata protocol error")

def arbLegacyLock : IO Unit := do
  let path ← request "arb.legacyLock" (.arr [.str "path",.str "node_modules/@s/a/node_modules/b"])
  unless path.get "name" == .str "b" && path.get "parent" == .arr [.str "@s/a"] &&
      path.get "path" == .arr [.str "@s/a",.str "b"] do
    throw (IO.userError "Legacy scoped path")
  let child ← request "arb.legacyLock" (.arr [.str "child",.str "",.str "@s/a"])
  unless child == .str "node_modules/@s/a" do throw (IO.userError "Legacy root path")
  let paths ← request "arb.legacyLock" (.arr [.str "resolve",.str "p/q",.str "n"])
  unless paths == .arr [.str "p/q/node_modules/n",.str "p/node_modules/n",.str "node_modules/n"] do
    throw (IO.userError "Legacy resolution order")
  let .error e := ArbLegacyLock.plan (.arr [.str "child",.str "p",.null]) |
    throw (IO.userError "Legacy name must be a string")
  unless e.code == "EAPIPROTOCOL" do throw (IO.userError "Legacy protocol")

def arbLockDocument : IO Unit := do
  let parts ← request "arb.lockDocument" (.str "<<<<<<<\n{}\n|||||||\n[]\n=======\n[1]\n>>>>>>>")
  unless parts == .arr [.str "[]",.str "{}",.str "[1]"] do
    throw (IO.userError "Conflict section order")
  let simple ← request "arb.lockDocument" (.str "{\"x\":\"=======\"}")
  unless simple == .null do throw (IO.userError "Partial conflict marker")
  let edits ← request "arb.lockDocument" (.arr [.str "merge",
    .obj [("x",.num 1),("y",.num 1),("z",.num 1)],.obj [("z",.num 2),("w",.num 2)]])
  unless edits == .arr [.arr [.str "remove",.arr [.str "y"]],.arr [.str "remove",.arr [.str "x"]],
      .arr [.str "replace",.arr [.str "z"]],.arr [.str "add",.arr [.str "w"]]] do
    throw (IO.userError "Conflict edit order")
  let .error e := ArbLockDocument.plan (.arr [.str "merge"]) |
    throw (IO.userError "Conflict missing documents")
  unless e.code == "EAPIPROTOCOL" do throw (IO.userError "Conflict protocol")

def arbHiddenLock : IO Unit := do
  let fresh ← request "arb.hiddenLock" (.arr [.str "visit",.str "node_modules/x",.num 100,.num 110,.bool true])
  unless fresh == .arr [.bool false,.null] do throw (IO.userError "Hidden lock tolerance")
  let removed ← request "arb.hiddenLock" (.arr [.str "finish",.arr [.str ""],.arr [.str "",.str "missing"]])
  unless removed == .str "missing from node_modules: missing" do throw (IO.userError "Hidden missing package")
  let extra ← request "arb.hiddenLock" (.arr [.str "extra",.obj [
    ("node_modules/.store/p@1/node_modules/p",.obj []),("packages/a",.obj []),
    ("packages/a/node_modules/x",.obj [])]])
  unless extra == .arr [.arr [.str "node_modules/.store/p@1"],
      .arr [.str "node_modules/.store/p@1/node_modules",.str "packages/a"]] do
    throw (IO.userError "Hidden lock store and workspace")
  let .error e := ArbHiddenLock.plan (.arr [.str "finish",.arr [.null],.arr []]) |
    throw (IO.userError "Hidden observed locations")
  unless e.code == "EAPIPROTOCOL" do throw (IO.userError "Hidden lock protocol error")

def arbLockLoad : IO Unit := do
  let rules ← request "arb.lockLoad" .null
  unless rules.get "files" == .arr [.arr [.str "package-lock.json",.str "yarn.lock"],
      .arr [.str "node_modules/.package-lock.json"]] &&
      rules.get "order" == .arr (Lockfile.keyOrder.map Json.str) do
    throw (IO.userError "Lock file order")
  unless ArbDecision.follow (· == "hidden") (rules.get "initial") == .str "default" &&
      ArbDecision.follow (· == "provided") (rules.get "version") == .str "input" &&
      ArbDecision.follow (· != "integrity") (rules.get "accept") == .bool false do
    throw (IO.userError "Lock selection programs")
  let .error e := ArbLockLoad.plan (.arr [.str "future",.str "5"]) |
    throw (IO.userError "Future lock must be rejected")
  unless e.code == "ELOCKFILEVERSION" &&
      e.message == "Unsupported lockfileVersion 5. This npm only supports up to 4. Please upgrade npm." do
    throw (IO.userError "Lock version error")

def arbLockEdge : IO Unit := do
  let rules ← request "arb.lockEdge" .null
  unless ArbDecision.follow (fun _ => true) (rules.get "lookup") == .bool false &&
      ArbDecision.follow (· == "entry") (rules.get "accepts") == .bool true &&
      ArbDecision.follow (· != "registry") (rules.get "rewrite") == .bool false do
    throw (IO.userError "Yarn edge rules")
  let source ← request "arb.lockEdge" (.arr [.str "default",.str "https://registry.yarnpkg.com/x"])
  let fixed ← request "arb.lockEdge" (.arr [.str "normalize",.str "https://registry.yarnpkg.com/x"])
  unless source == .bool true && fixed == .str "https://registry.npmjs.org/x" do
    throw (IO.userError "Yarn edge rewrite")
  let .error e := ArbLockEdge.plan (.arr [.str "default",.null]) |
    throw (IO.userError "Malformed locked address")
  unless e.code == "EAPIPROTOCOL" do throw (IO.userError "Locked edge protocol")

def arbLockFormat : IO Unit := do
  let order ← request "arb.lockFormat" (.arr [.arr [.bool true,.num 0],.arr [.bool false,.num 2],
    .arr [.bool false,.num 1],.arr [.bool true,.num 1],.arr [.bool false,.num 2]])
  unless order == .arr [.num 2,.num 1,.num 4,.num 0,.num 3] do
    throw (IO.userError "Lock format priorities and locale tie order")
  unless (← request "arb.lockFormat" (.arr [])) == .arr [] do
    throw (IO.userError "Empty lock format")
  let .error e := ArbLockFormat.plan (.arr [.arr [.bool false,.num ⟨-1,0⟩]]) |
    throw (IO.userError "Invalid formatting position")
  unless e.code == "EAPIPROTOCOL" do throw (IO.userError "Lock format protocol")

def arbLegacyWrite : IO Unit := do
  let rank ← request "arb.legacyWrite" (.arr [.str "rank",.str "node_modules/x/node_modules/@s/y"])
  unless rank == .arr [.num 3,.str "/@s/y"] do throw (IO.userError "Legacy edge ranking")
  let req ← request "arb.legacyWrite" (.arr [.str "requires",.str "/project/p",.str "file:./a/../b"])
  unless req == .str "file:b" do throw (IO.userError "Legacy file requirements")
  let source ← request "arb.legacyWrite" (.arr [.str "source",.str "remote",.str "git"])
  unless source == .arr [.bool true,.bool true,.bool false] do throw (IO.userError "Legacy source")
  let .error e := ArbLegacyWrite.plan (.arr [.str "rank",.bool false]) |
    throw (IO.userError "Legacy ranking requires location")
  unless e.code == "EAPIPROTOCOL" do throw (IO.userError "Legacy write protocol")

def arbLockCommit : IO Unit := do
  let rules ← request "arb.lockCommit" .null
  unless ArbDecision.follow (· == "modern") (rules.get "project") == .str "dependencies" &&
      ArbDecision.follow (· == "hidden") (rules.get "finalize") == .str "hidden" &&
      ArbDecision.follow (· != "hidden") (rules.get "extension") == .bool true do
    throw (IO.userError "Lock commit version rules")
  let dependency ← request "arb.lockCommit" (.arr [.str "dependency",.str "workspace/node_modules/pkg"])
  let sibling ← request "arb.lockCommit" (.arr [.str "dependency",.str "workspace/other_node_modules/pkg"])
  unless dependency == .bool true && sibling == .bool false do
    throw (IO.userError "Lock commit dependency paths")
  let .error e := ArbLockCommit.plan (.arr [.str "conversion",.str "path",.str "v1"]) |
    throw (IO.userError "Incomplete version transition")
  unless e.code == "EAPIPROTOCOL" do throw (IO.userError "Lock commit protocol")

def arbLockSave : IO Unit := do
  let rules ← request "arb.lockSave" .null
  unless ArbDecision.follow (· == "present") (rules.get "yarn") == .str "size" &&
      ArbDecision.follow (· != "hidden") (rules.get "warn") == .bool true &&
      ArbDecision.follow (· == "absent") (rules.get "missing") == .bool false do
    throw (IO.userError "Lock save options")
  let create ← request "arb.lockSave" (.arr [.str "target",.null])
  let update ← request "arb.lockSave" (.arr [.str "target",.arr [.bool true,.bool true]])
  unless create == .bool true && update == .bool false do
    throw (IO.userError "Lock save target")
  let .error e := ArbLockSave.plan (.arr [.str "directory",.bool false]) |
    throw (IO.userError "Accepted hidden lock with non-directory parent")
  unless e.code == "EUNSAFEFILE" do throw (IO.userError "Lock save directory guard")

def arbDependencies : IO Unit := do
  let rules ← request "arb.dependencies" .null
  unless ArbDecision.follow (· == "peerOptional") (rules.get "infer") == .bool true &&
      ArbDecision.follow (fun _ => true) (rules.get "assign") == .bool false do
    throw (IO.userError "Dependency inference and wildcard rules")
  let warning ← request "arb.dependencies"
    (.arr [.str "warning",.str "devDependencies",.str "dependencies",.str "a"])
  unless warning == .str "Removing devDependencies.a in favor of dependencies.a" do
    throw (IO.userError "Dependency replacement warning")
  let .error e := ArbDependencies.plan (.arr [.str "warning",.str "dependencies"]) |
    throw (IO.userError "Missing dependency fields")
  unless e.code == "EAPIPROTOCOL" do throw (IO.userError "Dependency edit protocol")

def arbNodeFlags : IO Unit := do
  let rules ← request "arb.nodeFlags" .null
  let lookup := fun key => ["nonempty","workspace","devOptional","hasDev","hasOptional"].contains key
  unless ArbDecision.follow lookup (rules.get "omit") == .bool true &&
      ArbDecision.follow (fun k => lookup k && k != "hasDev") (rules.get "omit") == .bool false &&
      ArbDecision.follow (· == "edge") (rules.get "workspace") == .str "absent" &&
      ArbDecision.follow (· == "preinstall") (rules.get "scripts") == .bool true do
    throw (IO.userError "Node flag rules")
  let .error e := ArbNodeFlags.plan (.bool true) | throw (IO.userError "Unexpected flags argument")
  unless e.code == "EAPIPROTOCOL" do throw (IO.userError "Node flags protocol")

def arbNodeInfo : IO Unit := do
  let id ← request "arb.nodeInfo"
    (.arr [.str "id",.bool false,.bool true,.bool true,.str "a",.str "b",.str "1"])
  let slot ← request "arb.nodeInfo"
    (.arr [.str "container",.bool true,.str "@s/x",.str "x",.str "@s",.str "node_modules"])
  let rules ← request "arb.nodeInfo" .null
  unless id == .str "a@npm:b@1" && slot == .bool true &&
      ArbDecision.follow (fun _ => false) (rules.get "lookup") == .str "missing" do
    throw (IO.userError "Node identity and paths")
  let .error e := ArbNodeInfo.plan (.arr [.str "container"]) |
    throw (IO.userError "Missing Node folder arguments")
  unless e.code == "EAPIPROTOCOL" do throw (IO.userError "Node path protocol")

def arbNodeBundle : IO Unit := do
  let rules ← request "arb.nodeBundle" .null
  unless ArbDecision.follow (· == "visit") (rules.get "search") == .str "incoming" &&
      ArbDecision.follow (· != "seen") (rules.get "search") == .str "ancestor" &&
      ArbDecision.follow (· == "found") (rules.get "matches") == .bool false do
    throw (IO.userError "Node bundle search")
  let .error e := ArbNodeBundle.plan (.str "edge") | throw (IO.userError "Unexpected bundle input")
  unless e.code == "EAPIPROTOCOL" do throw (IO.userError "Node bundle protocol")

def arbNodeExplain : IO Unit := do
  let rules ← request "arb.nodeExplain" .null
  unless ArbDecision.follow (· == "project") (rules.get "keep") == .bool true &&
      ArbDecision.follow (· == "source") (rules.get "finish") == .str "delegate" &&
      ArbDecision.follow (· == "cycle") (rules.get "finish") == .str "stop" &&
      ArbDecision.follow (· == "name") (rules.get "invalid") == .bool true do
    throw (IO.userError "Node explanation selection")
  let .error e := ArbNodeExplain.plan (.str "one") | throw (IO.userError "Unexpected explanation input")
  unless e.code == "EAPIPROTOCOL" do throw (IO.userError "Node explanation protocol")

def configPure : IO Unit := do
  unless ConfigPure.handlers.length == 20 do throw (IO.userError "Missing pure config handlers")
  for (key,_) in ConfigPure.handlers do
    for data in [Json.null,.str "",.arr [],.arr [.bool true,.bool false]] do
      let direct ← Runtime.Api.dispatch key data
      unless encode direct == encode (ConfigPure.dispatch key data) do
        throw (IO.userError s!"Config dispatch differs for {key}")
  let .ok rows := ConfigPure.dispatch "config.environment"
      (.arr [.arr [.str "npm_config_abc",.bool false],.arr [.str "unknown",.bool false]]) |
    throw (IO.userError "Config environment session")
  unless rows == .arr [.str "abc",.null] do throw (IO.userError "Config environment session result")
  for key in ["config.discover","config.save","unknown","arb.paths","exec.plan"] do
    let .error err := ConfigPure.dispatch key .null | throw (IO.userError "Config accepted other operation")
    unless err.code == "EAPIMETHOD" do throw (IO.userError "Config method refusal")

def arbNodeBins : IO Unit := do
  let bins ← request "arb.nodeBins" (.arr [.bool false,.bool true,
    .arr [.arr [.str "@s/tool",.str "bin/a"],.arr [.str "unused",.str "."]]])
  unless bins == .arr [.str ".bin",.arr [.str "tool"],.arr [.str "",.str ".cmd",.str ".ps1"],.bool false] do
    throw (IO.userError "Node executable paths")
  let manual ← request "arb.nodeBins" (.arr [.str "page",.str "doc/tool.1.gz"])
  unless manual == .arr [.str "man1",.str "tool.1.gz"] do throw (IO.userError "Manual path")
  let .error e := ArbNodeBins.plan (.arr [.str "page",.bool false]) |
    throw (IO.userError "Expected invalid manual path")
  unless e.code == "EAPIPROTOCOL" do throw (IO.userError "Executable path protocol")

def arbNodeOverrides : IO Unit := do
  let rules ← request "arb.nodeOverrides" .null
  unless ArbDecision.follow (· == "incoming") (rules.get "added") == .str "adopt" &&
      ArbDecision.follow (fun k => ["incoming","current"].contains k) (rules.get "added") == .str "conflict" &&
      ArbDecision.follow (· == "edge") (rules.get "reload") == .bool false do
    throw (IO.userError "Incoming override rules")
  let .error e := ArbNodeOverrides.plan (.arr [.str "conflict",.str "x",.str "1"]) |
    throw (IO.userError "Expected conflicting root dependency")
  unless e.code == "EOVERRIDE" && e.message == "Override for x@1 conflicts with direct dependency" do
    throw (IO.userError "Root override diagnostic")

def arbNodeDeps : IO Unit := do
  let rules ← request "arb.nodeDeps" .null
  unless ArbDecision.follow (fun _ => false) (rules.get "register") == .bool false &&
      ArbDecision.follow (· == "absent") (rules.get "register") == .bool true &&
      ArbDecision.follow (· == "optional") (rules.get "peerKind") == .str "peerOptional" &&
      rules.get "ordinary" == .arr [.arr [.str "dependencies",.str "prod"],
        .arr [.str "optionalDependencies",.str "optional"]] &&
      ArbDecision.follow (fun k => !["original","sourcePath"].contains k)
        (rules.get "dev") == .bool false &&
      ArbDecision.follow (· != "sourceTop") (rules.get "dev") == .bool true do
    throw (IO.userError "Dependency priority and development scope")
  if let .ok _ := ArbNodeDeps.plan (.arr []) then
    throw (IO.userError "Invalid dependency loader protocol")

def arbNodeRelations : IO Unit := do
  let rules ← request "arb.nodeRelations" .null
  let prefer := ["unbundled","parent","grand","found","replace","prefer"]
  unless ArbDecision.follow (fun k => prefer.contains k) (rules.get "dedupe") == .bool true &&
      ArbDecision.follow (fun k => k != "replace" && prefer.contains k) (rules.get "dedupe") == .bool false &&
      ArbDecision.follow (· == "self") (rules.get "identity") == .str "yes" &&
      ArbDecision.follow (· == "peer") (rules.get "permits") == .bool false do
    throw (IO.userError "Node comparison and deduplication precedence")
  let eq ← request "arb.nodeRelations"
    (.arr [.str "eq",.str "string",.str "v1.2.3+2",.str "string",.str "1.2.3"])
  unless eq == .bool true do throw (IO.userError "Deduplication ignores build metadata")
  let .error e := ArbNodeRelations.plan
      (.arr [.str "gt",.str "string",.str "bad",.str "number",.str ""]) |
    throw (IO.userError "Expected an invalid version")
  unless e.name == "TypeError" && e.message == "Invalid Version: bad" do
    throw (IO.userError "Version validation order")

def arbNodeData : IO Unit := do
  let rules ← request "arb.nodeData" .null
  unless ArbDecision.follow (· == "given") (rules.get "source") == .str "source" &&
      ArbDecision.follow (· == "none") (rules.get "bundle") == .str "empty" &&
      ArbDecision.follow (· == "explicit") (rules.get "overrideMode") == .str "given" &&
      ArbDecision.follow (· != "rootReal") (rules.get "attach") == .bool false &&
      ArbDecision.follow (· != "named") (rules.get "allowed") == .bool true &&
      ArbDecision.follow (· == "value") (rules.get "resolved") == .bool false do
    throw (IO.userError "Node data and virtual paths")
  if let .ok _ := ArbNodeData.plan (.arr []) then
    throw (IO.userError "Missing protocol rejection for node data")

def arbNodeMove : IO Unit := do
  let rules ← request "arb.nodeMove" .null
  unless ArbDecision.follow (· == "self") (rules.get "check") == .str "setting node to its own fsParent" &&
      ArbDecision.follow (· == "current") (rules.get "sameFs") == .bool true do
    throw (IO.userError "Filesystem parent rules")
  for (path,expected) in [("node_modules/a",Json.arr [.str "a",.str "a"]),
      ("/base/node_modules/@团队\\工具",.arr [.str "@团队\\工具",.str "@团队/工具"]),
      ("/x/node_modules/foo/",.null),("xnode_modules/bar",.null)] do
    let actual ← request "arb.nodeMove" (.arr [.str "name",.str path])
    unless actual == expected do throw (IO.userError "Moved node suffix")
  if let .ok _ := ArbNodeMove.plan (.arr [.str "name"]) then
    throw (IO.userError "Expected missing path error")

def arbNodeRoot : IO Unit := do
  let rules ← request "arb.nodeRoot" .null
  unless ArbDecision.follow (· == "ordinary") (rules.get "adopt") == .str "child" &&
      ArbDecision.follow (fun k => k != "ordinary") (rules.get "adopt") == .str "release" &&
      ArbDecision.follow (· == "otherLink") (rules.get "counterpart") == .str "attach" &&
      ArbDecision.follow (· != "lost") (rules.get "moveTarget") == .bool false do
    throw (IO.userError "Placement and link pairing")
  let loc ← request "arb.nodeRoot" (.arr [.str "child",.str "lib",.str "@s/a"])
  unless loc == .str "lib/node_modules/@s/a" do throw (IO.userError "Child location")
  if let .ok _ := ArbNodeRoot.plan (.arr [.str "child"]) then
    throw (IO.userError "Invalid child protocol")

def arbLink : IO Unit := do
  let rules ← request "arb.link" .null
  unless ArbDecision.follow (· == "parent") (rules.get "origin") == .str "parent" &&
      ArbDecision.follow (· == "given") (rules.get "initial") == .str "given" &&
      ArbDecision.follow (· == "next") (rules.get "update") == .str "pending" &&
      ArbDecision.follow (· == "match") (rules.get "visit") == .str "apply" &&
      ArbDecision.follow (· == "target") (rules.get "valid") == .bool false &&
      ArbDecision.follow (fun _ => true) (rules.get "update") == .str "keep" do
    throw (IO.userError "Link target and override precedence")
  if let .ok _ := ArbLink.plan (.arr []) then throw (IO.userError "Invalid link request accepted")

def arbQueryPlan : IO Unit := do
  let groups ← request "arb.queryPlan" (.str "#a, > *")
  unless groups == .arr [
      .arr [.str "initial",.arr [.arr [.str "initial",.str "replace",.arr [.str "id",.str "a"]]]],
      .arr [.str "empty",.arr [.arr [.str "inventory",.str "child",.arr [.str "all"]]]]] do
    throw (IO.userError "Query input sources")
  let rules ← request "arb.queryPlan" .null
  unless ArbDecision.follow (· == "flag") (rules.get "inherited") == .bool true &&
      ArbDecision.follow (· == "parent") (rules.get "fromLink") == .bool false do
    throw (IO.userError "Dependency class inheritance and store links")
  unless ArbQueryPlan.kind "prod" == .arr [.str "field",.arr [.str "dev"],.str "truth",.bool false] &&
      ArbQueryPlan.pseudo "deduped" "" ==
        .arr [.str "field",.arr [.str "target",.str "edgesIn",.str "size"],.str "above",.num 1] &&
      ArbQueryPlan.pseudo "invalid" "" ==
        .arr [.str "field",.arr [.str "edgesIn"],.str "some",.str "invalid"] do
    throw (IO.userError "Arborist selector paths and comparison operators")
  let .error e := ArbQueryPlan.plan (.str "[name") | throw (IO.userError "Unclosed selector")
  unless e.message == "Expected a closing square bracket." do throw (IO.userError "Selector error")

def arbQueryMatch : IO Unit := do
  for (q,result) in [(["attribute","~=","x","a x_y"], false),
      (["attribute","|=","x","x-y"], true), (["version","^1","infer","1.2.3"], true),
      (["version","^1","gt","1.2.3"], false), (["path","/p/**/a","/p/f/a"], true),
      (["path","/p/*","/p/.hidden"], false)] do
    let response ← request "arb.queryMatch" (.arr (q.map Json.str))
    unless response == .bool result do throw (IO.userError "Query value comparison")
  let .error e := ArbQueryMatch.plan (.arr [.str "validate",.str "bad"]) |
    throw (IO.userError "Invalid query range")
  unless e.code == "EQUERYINVALIDSEMVER" do throw (IO.userError "Range error code")
  let warn ← request "arb.queryMatch" (.arr [.str "validate",.str ""])
  unless warn == .str "usage of :semver() with no parameters is deprecated" do
    throw (IO.userError "Missing query warning")

def arbQueryUpdates : IO Unit := do
  let keys := [Json.str "2.0.0",.str "1.0.0+b",.str "1.0.0+a"]
  let sorted ← request "arb.queryUpdates" (.arr [.str "versions",.arr keys])
  let newer ← request "arb.queryUpdates" (.arr [.str "greater",.str "2.0.0",.str "string",.str "1.0.0"])
  let pre ← request "arb.queryUpdates" (.arr [.str "change",.str "1.0.0",.str "string",.str "1.0.0-b"])
  let hit ← request "arb.queryUpdates" (.arr [.str "edge",.str "2.0.0",.str "^1",.bool false])
  unless sorted == .arr [.str "1.0.0+b",.str "1.0.0+a",.str "2.0.0"] &&
      newer == .bool true && pre == .str "major" && hit == .bool true do
    throw (IO.userError "arborist version inspection")

def arbQueryNotices : IO Unit := do
  let metadata ← request "arb.queryNotices" .null
  let terms ← request "arb.queryNotices" (.arr [.str "compile",
    .arr [.arr [.arr [.str "*"],.arr [.str "1",.str "2"]]]])
  let applies ← request "arb.queryNotices"
    (.arr [.str "applies",.str "string",.str "1",.str "string",.str "1.0.0"])
  unless metadata.get "gzip" == .bool true && metadata.text "method" == "POST" &&
      terms == .arr [.arr [.null,.arr [.str "CWE-1",.str "CWE-2"]]] && applies == .bool true do
    throw (IO.userError "arborist query conditions")

def arbTracker : IO Unit := do
  let start ← request "arb.tracker" .null
  let second ← request "arb.tracker" (.arr [.str "step",.bool true,.bool true,
    .bool true,.bool true,.bool true])
  let more ← request "arb.tracker" (.arr [.str "extend",.num 1,.num 4])
  let done ← request "arb.tracker" (.arr [.str "finish",.num 1,.num 5])
  unless start == .arr [.num 0,.num 100,.bool false] && second == .str "skip" &&
      more == .arr [.num 1,.num 5,.bool false] && done == .arr [.num 5,.num 5,.bool true] do
    throw (IO.userError "arborist tracker events")

def arbRealpath : IO Unit := do
  let rules ← request "arb.realpath" .null
  let error ← request "arb.realpath" (.arr [.str "loop",.str "/sample"])
  let decision := ArbDecision.follow (fun k => k == "base" || k == "parent") (rules.get "step")
  unless rules.get "maximum" == .num 2000 && decision == .str "child" &&
      error == .arr [.str "ELOOP: too many symbolic links encountered, stat '/sample'",
        .obj [("errno",.num (-62)),("syscall",.str "stat"),("code",.str "ELOOP")]] do
    throw (IO.userError "arborist path cache trace")

def arbIsolated : IO Unit := do
  let schema ← request "arb.isolated" .null
  let scripts := ArbDecision.follow (· == "postinstall") (schema.get "scripts")
  unless (schema.get "initial").items.length == 19 && scripts == .bool true &&
      (schema.get "direct").items == [.str "location",.str "name",.str "package",.str "path"] &&
      (schema.get "options").items.length == 10 do
    throw (IO.userError "isolated node fields")

def arbDiffAction : IO Unit := do
  let rules ← request "arb.diffAction" .null
  let probe (ks : List String) (field : String) := ArbDecision.follow ks.contains (rules.get field)
  let inspect := probe ["ideal","actual","version","patch","kept"] "early"
  let patched := probe ["ideal","actual","version","kept"] "early"
  unless inspect == .str "inspect" && patched == .str "CHANGE" &&
      probe ["matches"] "stable" == .bool false &&
      probe ["unrecorded","bins","resolved"] "stable" == .bool true do
    throw (IO.userError "arborist diff choice")

def arbDiffScope : IO Unit := do
  let rules ← request "arb.diffScope" .null
  let edge := ArbDecision.follow (fun k => k == "destination" || k == "indirect") (rules.get "edge")
  unless edge == .bool true && (rules.get "seedEdge").items.length == 7 &&
      (rules.get "pushLink").items == [.str "ideal",.str "actual",.str "target"] do
    throw (IO.userError "arborist diff scope")

def arbDiffTree : IO Unit := do
  let order ← request "arb.diffTree" (.arr [.arr [.num 2,.num 1],.arr [.num 1,.num 3,.num 2,.num 0]])
  let rules ← request "arb.diffTree" .null
  let route := ArbDecision.follow (fun k => k == "changed") (rules.get "route")
  unless order == .arr [.num 2,.num 1,.num 3,.num 0] && route == .str "change" do
    throw (IO.userError "arborist diff tree order")

def arbPlacement : IO Unit := do
  let rules ← request "arb.placement" .null
  let choose := fun (keys : List String) k => ArbDecision.follow keys.contains (rules.get k)
  let lower ← request "arb.placement" (.arr [.str "string",.str "2.0.0-rc.1",.str "string",.str "2.0.0"])
  unless lower == .bool true &&
      choose ["current","error"] "initial" == .str "REPLACE" &&
      choose ["declared","peer","nested"] "initial" == .str "CONFLICT" &&
      choose ["versions","older","affected"] "upgrade" == .bool false &&
      choose ["versions","older","affected","fixed"] "upgrade" == .bool true &&
      choose ["peer","target"] "descend" == .bool false &&
      choose ["conflict"] "conclude" == .str "CONFLICT" do
    throw (IO.userError "arborist placement policy")

def arbPlaceConflict : IO Unit := do
  let rules ← request "arb.placeConflict" .null
  let choose := fun (keys : List String) k => ArbDecision.follow keys.contains (rules.get k)
  unless choose ["placed","strict"] "select" == .str "placed" &&
      choose ["self","strict"] "select" == .str "fail" &&
      choose ["self","strict","force"] "select" == .str "self" &&
      choose ["mine","force"] "select" == .str "warn" &&
      choose ["project","peer"] "source" == .str "mine" &&
      choose ["project","peer"] "incoming" == .str "entries" &&
      choose ["accepted"] "witness" == .bool false do
    throw (IO.userError "arborist conflict selection")

def arbPlacePrune : IO Unit := do
  let rules ← request "arb.placePrune" .null
  let choose := fun (keys : List String) k => ArbDecision.follow keys.contains (rules.get k)
  unless choose ["removable","descend"] "action" == .str "drop" &&
      choose ["descend"] "action" == .str "visit" &&
      choose [] "action" == .str "stop" &&
      choose ["outside","valid"] "prune" == .bool false &&
      choose ["lower","external","ordinary"] "movable" == .bool true &&
      choose ["rejected","peer","local"] "affected" == .bool false do
    throw (IO.userError "arborist pruning and replacement")

def arbPlace : IO Unit := do
  let rules ← request "arb.place" .null
  let choose := fun (keys : List String) k => ArbDecision.follow keys.contains (rules.get k)
  let spec ← request "arb.place" (.str "~1.2.3")
  unless spec == .str "want: ~1.2.3" &&
      choose ["parent","shallow","project"] "stop" == .bool true &&
      choose ["shallow","parent"] "stop" == .bool false &&
      choose ["conflict","full"] "keep" == .bool false &&
      choose ["conflict","self"] "keep" == .bool true &&
      choose ["invalid","peer","clean","accepted"] "pending" == .bool false do
    throw (IO.userError "arborist trial boundaries and pending peers")

def arbSignals : IO Unit := do
  let linux ← request "arb.signals" (.str "linux")
  let windows ← request "arb.signals" (.str "win32")
  let resize ← request "arb.signals" (.arr [.str "limit",.num 10,.num 10])
  let idle ← request "arb.signals" (.arr [.str "limit",.num 9,.num 10])
  let relay ← request "arb.signals" (.arr [.str "relay",.num 0])
  let busy ← request "arb.signals" (.arr [.str "relay",.num 1])
  unless linux.items.length == 18 && windows.items.length == 5 &&
      resize == .num 11 && idle == .null && relay == .bool true && busy == .bool false do
    throw (IO.userError "arborist signal capacity and final listener")

def arbPackumentCache : IO Unit := do
  let rules ← request "arb.packumentCache" (.num 1027)
  let bypass ← request "arb.packumentCache" (.arr [.str "bypass",.num 128])
  let estimate ← request "arb.packumentCache" (.arr [.str "estimate",.num 10001])
  let large := ArbDecision.follow (fun k => k == "known") (rules.get "band")
  unless rules.get "maxSize" == .num 256 && rules.get "maxEntrySize" == .num 128 &&
      bypass == .num 129 && estimate == .num 15001 && large == .str "bypass" do
    throw (IO.userError "arborist packument cache sizing")

def arbInstallScripts : IO Unit := do
  let rules ← request "arb.installScripts" .null
  let prepare ← request "arb.installScripts" (.str "file:local")
  let ordinary ← request "arb.installScripts" (.str "https://host/x/-/x-1.tgz")
  let data ← request "arb.installScripts" (.arr [.str "disk",
    .obj [("scripts",.obj [("install",.num 0),("postinstall",.str "metadata")])]])
  let choose := fun (keys : List String) k => ArbDecision.follow keys.contains (rules.get k)
  unless prepare == .bool true && ordinary == .bool false &&
      data.get "scripts" == .obj [("postinstall",.str "metadata")] &&
      choose ["missing"] "accept" == .bool false && choose [] "accept" == .bool true &&
      choose ["loaded"] "accept" == .bool false && choose ["empty","marked"] "hydrate" == .bool true do
    throw (IO.userError "arborist installation metadata")

def arbScriptIdentity : IO Unit := do
  let rules ← request "arb.scriptIdentity" .null
  let inStore ← request "arb.scriptIdentity" (.arr [.str "store", .arr [.str "/p"],
    .arr [.str "/p/node_modules/.store/x"]])
  let notStore ← request "arb.scriptIdentity" (.arr [.str "store", .arr [.str "/p"],
    .arr [.str "/p/node_modules/.store-other/x"]])
  let exact ← request "arb.scriptIdentity" (.arr [.str "exact",.str "1.0.0 || 2.0.0"])
  let choose := fun (keys : List String) k => ArbDecision.follow keys.contains (rules.get k)
  unless inStore == .bool true && notStore == .bool false && exact == .bool true &&
      choose ["unknown","store","empty"] "delegate" == .bool true &&
      choose ["registry","named"] "consensus" == .bool false do
    throw (IO.userError "arborist script identity candidates")

def arbScriptPolicy : IO Unit := do
  let rules ← request "arb.scriptPolicy" .null
  let pinned ← request "arb.scriptPolicy" (.arr [.str "registry", .str "x@1.2.3", .null])
  let broad ← request "arb.scriptPolicy" (.arr [.str "registry", .str "x@^1", .str "1.2.3"])
  let disjunction ← request "arb.scriptPolicy"
    (.arr [.str "registry", .str "x@1.2.3 || 2.3.4", .str "1.2.3"])
  let denied ← request "arb.scriptPolicy" (.arr [.str "verdict",.arr [.bool true,.bool false]])
  let unreviewed ← request "arb.scriptPolicy" (.arr [.str "verdict",.arr []])
  unless (ArbDecision.follow ["present","object"].contains (rules.get "eligibility")) == .bool false &&
      pinned == .null && disjunction == .bool true && broad == .bool false &&
      denied == .bool false && unreviewed == .null do
    throw (IO.userError "arborist script policy decision")

def arbReview : IO Unit := do
  let rules ← request "arb.review" .null
  let choose := fun (keys : List String) k => ArbDecision.follow keys.contains (rules.get k)
  let row := Json.arr [.str "dep",.str "@2.0.0",.arr [.arr [.str "preinstall", .str "a"],
    .arr [.str "install", .str "b"]]]
  let text ← request "arb.review" (.arr [.str "1", .arr [row], .str "guide"])
  unless choose ["ignored"] "stop" == .bool false &&
      choose ["ignored","omit"] "stop" == .bool true &&
      choose ["skip","extraneous","parentless"] "exclude" == .bool false &&
      choose ["skip","extraneous","parentless","unlinked"] "exclude" == .bool true &&
      text == .str (CLI.BuildLog.strictText ["  dep@2.0.0 (preinstall: a; install: b)"] "guide") do
    throw (IO.userError "arborist review selection and message")

def arbConstructor : IO Unit := do
  let rules ← request "arb.constructor" .null
  let address ← request "arb.constructor" (.str "https://example.test/a///")
  let choose := fun (keys : List String) k => ArbDecision.follow keys.contains (rules.get k)
  unless address == .str "https://example.test/a/" &&
      (rules.get "versions") == .arr [.num 1,.num 2,.num 3] &&
      choose ["filtered","global"] "conflict" == .bool true &&
      choose ["global","configured"] "strategy" == .str "shallow" &&
      choose ["configured"] "strategy" == .str "setting" &&
      choose [] "strategy" == .str "hoisted" do
    throw (IO.userError "arborist constructor selection")

def arbWorkspaceSet : IO Unit := do
  let rules ← request "arb.workspaceSet" .null
  let merged ← request "arb.workspaceSet" (.arr [.str "finish",.arr [.num 1,.num 2],
    .arr [.num 2,.num 3,.num 1,.num 3,.num 4]])
  let missing ← request "arb.workspaceSet" (.arr [.str "missing", .str "pkg"])
  unless merged == .arr [.num 1,.num 2,.num 3,.num 4] &&
      missing == .str "pkg in filter set, but no workspace folder present" &&
      ArbDecision.follow ["selected"].contains (rules.get "incoming") == .bool true &&
      ArbDecision.follow ["target"].contains (rules.get "direct") == .bool false do
    throw (IO.userError "arborist workspace selection and extras")

def arbWorkspaceMap : IO Unit := do
  let spec ← request "arb.workspaceMap" (.arr [.str "patterns", .arr [.str "!!./w/*", .str "!/w/b"]])
  let paths ← request "arb.workspaceMap" (.arr [.str "order",
    .arr [.arr [.str "b",.str "x"],.arr [.str "a",.str "b"]],.arr [.str "x"]])
  let kept ← request "arb.workspaceMap" (.arr [.str "include", .arr [
    .arr [.str "w/*",.bool true],.arr [.str "w/a",.bool true]]])
  unless spec == .arr [.bool true, .arr [.arr [.bool false,.str "w/*"],.arr [.bool true,.str "w/b"]]] &&
      paths == .arr [.str "b",.str "a",.str "b"] && kept == .arr [.str "w/a"] do
    throw (IO.userError "arborist lockfile workspace order")

def arbManifest : IO Unit := do
  let data := Json.obj [("name",.str "x"),("version", .str "1.0.0"), ("_old",.bool true),
    ("scripts",.obj [("test",.str "text"),("bad",.bool false)])]
  let pkg ← request "arb.manifest" (.arr [.str "normalize",data,.str "./tools",
    .arr [.str "one", .str ".hidden", .str "sub/one", .str "two"]])
  unless (pkg.get? "_old").isNone && pkg.text "_id" == "x@1.0.0" &&
      pkg.get "bin" == .obj [("one",.str "tools/sub/one"),("two",.str "tools/two")] &&
      pkg.get "scripts" == .obj [("test",.str "text")] do
    throw (IO.userError "arborist disk manifest normalization")

def arbWorkspaceDisk : IO Unit := do
  let folders ← request "arb.workspaceDisk" (.arr [.str "folders",.arr [.str "w/*",.str "m/"]])
  let same ← request "arb.workspaceDisk" (.arr [.str "validate",.arr [
    .arr [.str "x", .arr [.str "/m/x",.str "/m/x"]]]])
  let .error e := ArbWorkspaceDisk.plan (.arr [.str "validate", .arr [
    .arr [.str "x",.arr [.str "/m/x",.str "/w/x"]]]]) | throw (IO.userError "duplicate workspace accepted")
  unless folders == .arr [.str "w/*/",.str "m/"] && same == .arr [.str "/m/x"] &&
      e.code == "EDUPLICATEWORKSPACE" do
    throw (IO.userError "arborist disk workspace rules")

def arbVirtualEdges : IO Unit := do
  let rules ← request "arb.virtualEdges" .null
  let choose := fun (keys : List String) k => ArbDecision.follow keys.contains (rules.get k)
  unless choose ["onDisk"] "inspect" == .bool false &&
      choose ["defined","optional"] "move" == .bool true &&
      choose ["found","sameKind","sameSpec"] "agree" == .bool true &&
      choose ["found","sameSpec"] "agree" == .bool false &&
      (rules.get "order").items.map Json.string? == ["dev","optional","peer","peerOptional","prod","workspace"].map some do
    throw (IO.userError "arborist virtual root agreement")

def arbVirtual : IO Unit := do
  let rules ← request "arb.virtual" .null
  let choose := fun (keys : List String) k => ArbDecision.follow keys.contains (rules.get k)
  let supplied ← request "arb.virtual" (.arr [.str "open",.bool false,.bool true])
  let link ← request "arb.virtual" (.arr [.str "link",.str "node_modules/p",.str "w",.bool true])
  let .error lock := ArbVirtual.plan (.arr [.str "open",.bool false,.bool false]) |
    throw (IO.userError "accepted a missing lock")
  let .error target := ArbVirtual.plan (.arr [.str "link",.str "a",.str "b",.bool false]) |
    throw (IO.userError "accepted a missing target")
  unless choose ["optional"] "mixed" == .bool true && choose ["nonRoot"] "reset" == .bool false &&
      choose ["bundled","declared"] "bundle" == .bool false && supplied == .null && link == .null &&
      lock.code == "ENOLOCK" && target.code == "EMISSINGTARGET" &&
      target.message == (Graph.Virtual.missing "a" "b").message do
    throw (IO.userError "arborist virtual loader")

def arbActualPaths : IO Unit := do
  let visible ← request "arb.actualPaths" (.arr [.str "names",.bool true,
    .arr [.str ".gone",.str "@scope\\.bak",.str "@scope/pkg",.str "pkg",.str "pkg"]])
  let upper ← request "arb.actualPaths" (.arr [.str "parents",.str "/p",.str "/p/lib/a"])
  let top ← request "arb.actualPaths" (.arr [.str "parents",.null,.str "/"])
  unless visible == .arr [.str "@scope/pkg",.str "pkg",.str "pkg"] &&
      upper == .arr [.str "/p/lib",.str "/p"] && top == .arr [.str "/"] do
    throw (IO.userError "arborist actual paths")

def arbActual : IO Unit := do
  let steps := fun g i c => Json.arr [.str "steps",.bool g,.bool i,.bool c]
  let cache ← request "arb.actual" (steps false false true)
  let normal ← request "arb.actual" (steps false false false)
  let global ← request "arb.actual" (steps true true false)
  let .error err := ArbActual.plan (steps true false true) |
    throw (IO.userError "arborist global hidden lock accepted")
  unless cache == .arr [.str "map",.str "synthesize",.str "transplant"] &&
      normal.items.contains (.str "find") && !global.items.contains (.str "find") &&
      global.items.getLast? == some (.str "dependencies") && err.code == "EAPIPROTOCOL" do
    throw (IO.userError "arborist actual tree actions")

def arbInstallChecks : IO Unit := do
  let node ← request "arb.installChecks" (.arr [.str "engines",.str "1.0.0",.str "2.0.0",
      .str ">=2",.str "2",.bool true])
  let npm ← request "arb.installChecks" (.arr [.str "engines",.str "1.0.0",.str "2.0.0",
      .str ">=2",.str "3",.bool true])
  let malformed ← request "arb.installChecks" (.arr [.str "check",.str "linux",.arr [.null]])
  let blocked ← request "arb.installChecks" (.arr [.str "check",.str "linux",.arr [.str "!linux",.null]])
  let family ← request "arb.installChecks" (.arr [.str "report",.bool false,.arr [.str "/lib/ld-musl-x"]])
  unless node == .bool true && npm == .bool false && malformed == .null &&
      blocked == .bool false && family == .str "musl" do
    throw (IO.userError "arborist install checks")

def arbIdealSettings : IO Unit := do
  let rules ← request "arb.idealSettings" .null
  let test := fun (keys : List String) name => ArbDecision.follow keys.contains (rules.get name)
  let name ← request "arb.idealSettings" (.arr [.bool true,.str "@s/x",.str "@s/x"])
  let .error rm ← Runtime.Api.dispatch "arb.idealSettings" (.arr [.bool false,.str "./a",.null])
    | throw (IO.userError "removed a path")
  let .error update ← Runtime.Api.dispatch "arb.idealSettings" (.arr [.bool true,.str "p@1",.str "p"])
    | throw (IO.userError "updated a range")
  unless test ["noAdd","noRemove","noUpdate","global"] "globalError" == .bool true &&
      test ["noAdd","noRemove","global"] "globalError" == .bool false &&
      test ["all"] "reset" == .bool true && test ["named"] "mutate" == .bool true &&
      test ["array"] "updateKind" == .str "names" && name == .null &&
      rm.code == "ERMARGS" && rm.message.endsWith "npm rm <pkg>" &&
      update.code == "EUPDATEARGS" && update.message.endsWith "npm update p" do
    throw (IO.userError "arborist ideal tree settings")

def arbIdealChecks : IO Unit := do
  let rules ← request "arb.idealChecks" .null
  let test := fun (keys : List String) name => ArbDecision.follow keys.contains (rules.get name)
  unless test [] "required" == .bool true && test ["omit"] "required" == .bool false &&
      test ["optional","omit"] "active" == .bool true && test ["optional","inert"] "active" == .bool false &&
      test ["devEngines"] "dev" == .bool false && test ["root","devEngines"] "dev" == .bool true &&
      test ["optional","strict"] "failure" == .str "disable" &&
      test ["internal","optional"] "failure" == .str "stop" &&
      test ["strict"] "failure" == .str "stop" && test [] "failure" == .str "warn" do
    throw (IO.userError "arborist ideal tree checks")

def arbIdealFinish : IO Unit := do
  let rules ← request "arb.idealFinish" .null
  let ignored ← request "arb.idealFinish" (.arr [.str "module",.str "a"])
  let selector ← request "arb.idealFinish" (.arr [.str "selector",.str "x",.str "2.0.0"])
  let test := fun (keys : List String) name => ArbDecision.follow keys.contains (rules.get name)
  unless rules.get "steps" == .arr [.str "check",.str "patches",.str "package",.str "module"] &&
      test ["workspace"] "member" == .bool false && test ["workspace","target"] "member" == .bool true &&
      test ["workspace","target","file"] "localFile" == .bool false &&
      test ["workspace","target","nonroot","file"] "localFile" == .bool true &&
      ignored == .arr [.str "npm-extension",.str "\".npm-extension\" in workspace a is ignored; it is only honored at the workspace root"] &&
      selector == .arr [.str "packageExtensions",
        .str "selector matches workspace package x@2.0.0; edit its package.json directly instead of using packageExtensions"] do
    throw (IO.userError "arborist ideal tree finish")

def arbIdealExtensions : IO Unit := do
  let rules ← request "arb.idealExtensions" .null
  let test := fun (keys : List String) name => ArbDecision.follow keys.contains (rules.get name)
  unless rules.get "layers" == .arr [.str "npm", .str "package"] && rules.get "memoize" == .bool false &&
      test ["disk"] "refresh" == .bool false && test ["changed","disk"] "refresh" == .bool true &&
      test ["module","link"] "skip" == .bool true && test ["link"] "skip" == .bool false &&
      test ["project"] "skip" == .bool true && test ["workspace"] "skip" == .bool true &&
      test ["prior"] "affected" == .bool true && test ["matches"] "affected" == .bool true &&
      test [] "affected" == .bool false do
    throw (IO.userError "arborist ideal tree extension refresh")

def arbIdealQueue : IO Unit := do
  let rules ← request "arb.idealQueue" .null
  let test := fun (keys : List String) name => ArbDecision.follow keys.contains (rules.get name)
  unless test ["peerOptional","readOnly","unchanged","missing"] "problem" == .bool false &&
      test ["peerOptional","readOnly","invalid"] "problem" == .bool true &&
      test ["missing"] "problem" == .bool true && test [] "problem" == .bool false &&
      test ["present"] "insert" == .str "skip" && test [] "insert" == .str "append" &&
      test ["sorted"] "take" == .str "shift" && test [] "take" == .str "sort" &&
      test ["shallower"] "priority" == .str "first" && test ["deeper"] "priority" == .str "last" &&
      test [] "priority" == .str "path" do
    throw (IO.userError "arborist ideal tree queue")

def arbIdealInit : IO Unit := do
  let rules ← request "arb.idealInit" .null
  let test := fun (keys : List String) name => ArbDecision.follow keys.contains (rules.get name)
  unless test ["global","all"] "source" == .str "global" &&
      test ["disabled"] "source" == .str "reset" && test [] "source" == .str "virtual" &&
      test ["partial","local","absent"] "actual" == .bool true &&
      test ["global","named"] "actual" == .bool true && test ["global"] "actual" == .bool false &&
      test ["same"] "rootKind" == .str "node" && test [] "rootKind" == .str "link" &&
      test ["json"] "fatal" == .bool true && test ["internal"] "fatal" == .bool true &&
      test [] "fatal" == .bool false do
    throw (IO.userError "arborist ideal tree initialization")

def arbIdealFlags : IO Unit := do
  let rules ← request "arb.idealFlags" .null
  let fix := fun d c s p => request "arb.idealFlags" (.arr [.bool d,.bool c,.bool s,.bool p])
  let fresh ← fix false true true true
  let changed ← fix true true false true
  let suspect ← fix true false true true
  let keep ← fix true true false false
  let test := fun (keys : List String) name => ArbDecision.follow keys.contains (rules.get name)
  unless fresh == .arr [.str "calculate"] && changed == .arr [.str "reset",.str "calculate",.str "prune"] &&
      suspect == .arr [.str "root",.str "prune"] && keep == .arr [.str "reset",.str "calculate"] &&
      test ["optional"] "failure" == .str "disable" && test [] "failure" == .str "throw" &&
      test ["parent","dependency","outside"] "excluded" == .bool false &&
      test ["parent","dependency","outside","active"] "excluded" == .bool true do
    throw (IO.userError "arborist ideal tree flags")

def arbIdealProblems : IO Unit := do
  let rules ← request "arb.idealProblems" .null
  let test := fun (keys : List String) name =>
    ArbDecision.follow keys.contains (rules.get name) == .bool true
  unless test ["project"] "local" && !(test ["bundled","regular","missing"] "issue") &&
      !(test ["present","failed","invalid","saving"] "issue") &&
      !(test ["missing","requested"] "issue") && test ["missing","explicit"] "issue" &&
      test ["present","invalid","requested"] "issue" && !(test ["present","invalid"] "issue") &&
      !(test ["present","workspace","named"] "issue") && test ["present","report","vulnerable"] "issue" &&
      test ["present","vulnerable"] "retry" && test ["named"] "retry" &&
      test ["unresolved","peerOptional","implicit"] "search" &&
      !(test ["name","satisfies"] "eligible") && test ["name","outside","satisfies"] "eligible" do
    throw (IO.userError "arborist unresolved edges")

def arbIdealUpdates : IO Unit := do
  let rules ← request "arb.idealUpdates" .null
  let test := fun (keys : List String) name => ArbDecision.follow keys.contains (rules.get name)
  unless test ["local","names"] "enqueue" == .bool true && test ["names"] "enqueue" == .bool false &&
      test ["global","all"] "scan" == .bool true && test ["global"] "scan" == .bool false &&
      test ["named","nested"] "affected" == .bool false && test ["named","nested","outside"] "affected" == .bool true &&
      test ["named"] "include" == .bool true && test ["symbolic"] "link" == .bool false &&
      (← request "arb.idealUpdates" (.arr [])) == .str "*" &&
      (← request "arb.idealUpdates" (.arr [.str "/p"])) == .str "file:/p" do
    throw (IO.userError "arborist global update requests")

def arbIdealAdd : IO Unit := do
  let rules ← request "arb.idealAdd" .null
  let test := fun (keys : List String) name => ArbDecision.follow keys.contains (rules.get name)
  unless test ["raw","tag"] "tag" == .bool true && test ["tag"] "tag" == .bool false &&
      test ["unnamed"] "lookup" == .bool true && test ["workspace"] "root" == .bool true &&
      test ["excluded"] "bypassAge" == .bool false && test ["before","excluded"] "bypassAge" == .bool true &&
      test ["file"] "rewrite" == .str "relative" && test ["directory"] "rewrite" == .str "realpath" &&
      test [] "rewrite" == .str "keep" &&
      (← request "arb.idealAdd" (.arr [.str "pin",.str "@s/p",.str "2.1.0"])) == .str "@s/p@2.1.0" &&
      (← request "arb.idealAdd" (.arr [.str "local",.str "../dep"])) == .str "file:../dep" do
    throw (IO.userError "arborist resolved additions")

def arbIdealReport : IO Unit := do
  let rules ← request "arb.idealReport" .null
  let test := fun (keys : List String) name => ArbDecision.follow keys.contains (rules.get name)
  unless test ["report","entries"] "active" == .bool true && test ["report","top"] "top" == .bool false &&
      test ["force","report","top"] "top" == .bool true &&
      test ["outside","notWorkspace","available"] "action" == .str "manual" &&
      test ["outside","available"] "action" == .str "update" && test [] "action" == .str "unavailable" &&
      (← request "arb.idealReport" (.arr [.str "update",.str "n",.str "2.0.0",.bool true])) ==
        .arr [.str "audit",.str "Updating n to 2.0.0, which is a SemVer major change.",.str "n@2.0.0"] do
    throw (IO.userError "arborist existing report")

def arbIdealRequests : IO Unit := do
  let rules ← request "arb.idealRequests" .null
  let test := fun (keys : List String) name => ArbDecision.follow keys.contains (rules.get name)
  unless test ["workspaces","root"] "targets" == .str "both" &&
      test ["root"] "targets" == .str "project" && test ["workspaces"] "targets" == .str "members" &&
      test ["present"] "nonempty" == .bool false && test ["add","added"] "refresh" == .bool true &&
      test ["remove","removed"] "refresh" == .bool true && test ["global"] "refresh" == .bool true &&
      test ["remove"] "refresh" == .bool false && test ["same"] "belongs" == .bool true &&
      rules.get "delete" == .str "DELETE" do
    throw (IO.userError "arborist workspace requests")

def arbIdealTasks : IO Unit := do
  let rules ← request "arb.idealTasks" .null
  let test := fun (keys : List String) => ArbDecision.follow keys.contains (rules.get "refill")
  let width := fun n m => request "arb.idealTasks" (.arr [.num n,.num m])
  unless (← width 0 0) == .num 0 && (← width 1 5) == .num 1 && (← width 7 10) == .num 6 &&
      (← width 32 3) == .num 3 && test ["failed","idle","pending"] == .str "stop" &&
      test ["failed","pending"] == .str "run" && test ["idle"] == .str "resolve" &&
      test [] == .str "wait" do
    throw (IO.userError "arborist ideal tree task concurrency")

def arbIdealInflate : IO Unit := do
  let rules ← request "arb.idealInflate" .null
  let test := fun (keys : List String) name => ArbDecision.follow keys.contains (rules.get name)
  unless test ["loaded","old"] "legacy" == .bool true && test ["ancient"] "start" == .bool false &&
      test ["nonempty","legacy"] "start" == .bool true && test ["default"] "warn" == .bool true &&
      test ["dependency"] "visit" == .bool false && test ["dependency","installed"] "visit" == .bool true &&
      test ["resolved","noVersion"] "useResolved" == .bool true &&
      test ["resolved","file"] "useResolved" == .bool true && test ["default"] "promote" == .bool false &&
      (← request "arb.idealInflate" (.arr [.str "heading",.bool false])) == .str "old lockfile" &&
      (← request "arb.idealInflate" (.arr [.str "failure",.str "p",.str "1"])) ==
        .str "Could not fetch metadata for p@1" do
    throw (IO.userError "arborist supplemental metadata")

def arbIdealManifest : IO Unit := do
  let rules ← request "arb.idealManifest" .null
  let test := fun (keys : List String) name => ArbDecision.follow keys.contains (rules.get name)
  let check := fun kind value owner =>
    request "arb.idealManifest" (.arr [.str "policy",.str kind,.str value,.bool owner])
  unless test ["workspace"] "owner" == .bool true && test [] "owner" == .bool false &&
      test ["known"] "reuse" == .str "reuse" && test [] "reuse" == .str "load" &&
      (← check "file" "root" true) == .null && (← check "remote" "all" false) == .null &&
      (← check "directory" "none" true) ==
        .arr [.str "EALLOWDIRECTORY",.str "Fetching packages of type \"directory\" have been disabled"] &&
      (← check "git" "root" false) ==
        .arr [.str "EALLOWGIT",.str "Fetching non-root packages of type \"git\" have been disabled"] do
    throw (IO.userError "arborist manifest loading rules")

def arbIdealCandidate : IO Unit := do
  let rules ← request "arb.idealCandidate" .null
  let test := fun (keys : List String) name => ArbDecision.follow keys.contains (rules.get name)
  let internal := fun raw =>
    request "arb.idealCandidate" (.arr [.str "internal",.str "/p",.str "/p/q",.str raw])
  unless test ["directory","direct","internal"] "link" == .bool true &&
      test ["directory","noCopy","workspace"] "link" == .bool false &&
      test ["found","workspace"] "reuse" == .bool false &&
      test ["found","workspace","satisfied"] "reuse" == .bool true &&
      test ["missing","registry"] "incomplete" == .bool true &&
      (← internal "file:../b") == .bool true && (← internal "file:../../p2") == .bool false &&
      (← request "arb.idealCandidate" (.arr [.str "rebase",.str "/p/q",.str "file:../b"])) == .str "file:/p/b" &&
      (← request "arb.idealCandidate" (.arr [.str "missing",.str "u"])) ==
        .arr [.str "EINCOMPLETEMANIFEST",.str "incomplete manifest for u, missing version"] do
    throw (IO.userError "ideal candidate decisions")
  let .error err ← Runtime.Api.dispatch "arb.idealCandidate" (.arr [.str "missing"])
    | throw (IO.userError "malformed candidate name accepted")
  unless err.code == "EAPIPROTOCOL" do throw (IO.userError "malformed candidate error")

def arbIdealEdge : IO Unit := do
  let rules ← request "arb.idealEdge" .null
  let test := fun (keys : List String) name => ArbDecision.follow keys.contains (rules.get name)
  unless test ["reuse"] "cached" == .bool false &&
      test ["advisory","invalid"] "retry" == .bool true &&
      test ["second"] "refine" == .bool false &&
      test ["second","valid"] "refine" == .bool true &&
      test ["primary"] "required" == .bool false &&
      test ["primary","advisory","secondary","nonOptional"] "required" == .bool true &&
      test ["regular","secondary","nonOptional"] "required" == .bool false &&
      test ["global","project"] "skip" == .bool true &&
      test ["found","valid"] "available" == .bool true &&
      test ["present"] "accept" == .bool false do
    throw (IO.userError "virtual root and advisory requests")
  let .error err ← Runtime.Api.dispatch "arb.idealEdge" (.arr [.str "skip"])
    | throw (IO.userError "unexpected edge query")
  unless err.code == "EAPIPROTOCOL" do throw (IO.userError "edge query error")

def arbIdealPeers : IO Unit := do
  let rules ← request "arb.idealPeers" .null
  let test := fun (keys : List String) name => ArbDecision.follow keys.contains (rules.get name)
  unless test ["peer","valid","present"] "pending" == .bool false &&
      test ["peer","valid"] "pending" == .bool true &&
      test ["missing"] "omit" == .bool true &&
      test ["external","lenient"] "allow" == .bool true &&
      test ["external"] "allow" == .bool false &&
      test ["failed"] "tolerate" == .bool true &&
      test ["attached"] "after" == .str "fail" && test [] "after" == .str "stop" &&
      test ["optional"] "after" == .str "mark" && test ["valid","allow"] "after" == .str "next" &&
      rules.get "code" == .str "ERESOLVE" do
    throw (IO.userError "recursive peer conflict policy")
  let .error err ← Runtime.Api.dispatch "arb.idealPeers" (.obj [])
    | throw (IO.userError "unexpected peer query")
  unless err.code == "EAPIPROTOCOL" do throw (IO.userError "peer query error")

def arbIdealPlacement : IO Unit := do
  let rules ← request "arb.idealPlacement" .null
  let test := fun (keys : List String) name => ArbDecision.follow keys.contains (rules.get name)
  unless test ["invalid","clear"] "broken" == .bool true &&
      test ["invalid"] "broken" == .bool false &&
      test ["seen","saving"] "incoming" == .str "retry" &&
      test ["seen","requested"] "incoming" == .str "keep" &&
      test ["seen","readOnly","requested"] "incoming" == .str "retry" &&
      test ["absent"] "incoming" == .str "add" &&
      test ["present","link"] "link" == .bool false &&
      test ["present","link","target"] "link" == .bool true do
    throw (IO.userError "placement queue and prefetch")
  let .error err ← Runtime.Api.dispatch "arb.idealPlacement" (.arr [.str "incoming"])
    | throw (IO.userError "unexpected placement query")
  unless err.code == "EAPIPROTOCOL" do throw (IO.userError "placement query error")

def arbIdealLinks : IO Unit := do
  let rules ← request "arb.idealLinks" .null
  let test := fun (keys : List String) name => ArbDecision.follow keys.contains (rules.get name)
  unless test ["unplaced"] "skip" == .bool true &&
      test ["external","nofollow"] "skip" == .bool true &&
      test ["external"] "skip" == .bool false &&
      test ["parent","fresh"] "unseen" == .bool true &&
      test ["fsParent"] "unseen" == .bool false &&
      test ["unseen"] "queue" == .bool true &&
      test ["follow","orphan"] "queue" == .bool false &&
      test ["follow","orphan","detached"] "queue" == .bool true do
    throw (IO.userError "ideal links and live parents")
  let .error err ← Runtime.Api.dispatch "arb.idealLinks" (.arr [.str "queue"])
    | throw (IO.userError "unexpected links query")
  unless err.code == "EAPIPROTOCOL" do throw (IO.userError "links query error")

def arbIdealBuild : IO Unit := do
  let rules ← request "arb.idealBuild" .null
  let test := fun (keys : List String) name => ArbDecision.follow keys.contains (rules.get name)
  unless test ["seen"] "skip" == .bool true &&
      test [] "skip" == .bool false &&
      test ["defined","array"] "bundled" == .bool false &&
      test ["complete","nonRoot","resolved","bundled"] "open" == .bool false &&
      test ["complete","nonRoot","resolved","bundled","active"] "open" == .bool true &&
      test ["registry"] "registry" == .str "registry" &&
      test [] "registry" == .str "original" &&
      (← request "arb.idealBuild" (.str "")) == .str "idealTree:#root" &&
      (← request "arb.idealBuild" (.str "node_modules/x")) == .str "idealTree:node_modules/x" do
    throw (IO.userError "ideal queue and complete bundle checks")
  let .error err ← Runtime.Api.dispatch "arb.idealBuild" (.arr [.str "queue"])
    | throw (IO.userError "unexpected build query")
  unless err.code == "EAPIPROTOCOL" do throw (IO.userError "ideal build query error")

def arbIdealFetch : IO Unit := do
  let input := fun (root : Bool) policy => Json.arr [.str "/work",.str "/home",.str "/work/sub",
    .str "demo",.str "../local",.obj [("directory",.str policy)],.bool root]
  let .arr [.str "directory",_,info] ← request "arb.idealFetch" (input true "root")
    | throw (IO.userError "root directory manifest")
  unless info.text "fetch" == "/work/local" && info.get "hooks" == .bool false &&
      info.get "write" == .bool false do throw (IO.userError "directory manifest plan")
  for data in [input false "root",input true "none",input false "none"] do
    let .error e := ArbIdealFetch.plan data | throw (IO.userError "unexpected directory permission")
    unless e.code == "EALLOWDIRECTORY" do throw (IO.userError "directory policy error")
  unless (← request "arb.idealFetch" (.str "sha1-abcd")) == .str "sha1-abcd" &&
      (← request "arb.idealFetch" (.str "invalid")) == .null do throw (IO.userError "manifest claim")
  let entry := fun (name raw : String) (dir : Bool) => (do
    let .ok (some path) := Vnpm.Archive.path name | throw (IO.userError "archive path")
    return ({path, mode := 0o644, bytes := raw.toUTF8, directory := dir} : Vnpm.Archive.Entry) : IO _)
  let first ← entry "package/package.json" "{}" false
  let second ← entry "package/package.json" "{\r\n\t\"name\": \"demo\", \"version\": \"2\"}" false
  let other ← entry "package/a/package.json" "{" false
  let folder ← entry "package/package.json/" "{" true
  let .ok result := ArbIdealFetch.archive (.ok #[first,second,other,folder])
    | throw (IO.userError "archive manifest")
  let .arr [pkg,.str "\r\n",.str "\t",.null] := result.metadata
    | throw (IO.userError "archive formatting")
  unless pkg.text "_id" == "demo@2" && result.body.isEmpty do throw (IO.userError "archive fields")
  let invalidJson ← entry "package/package.json" "{" false
  for entries in [#[],#[other,folder],#[first,invalidJson]] do
    let .error e := ArbIdealFetch.archive (.ok entries) | throw (IO.userError "missing manifest")
    unless e.code == "TAR_BAD_ARCHIVE" do throw (IO.userError "archive error")

def arbIdealExtract : IO Unit := do
  let root := "/test/cache"
  let path := "/test/cache/tmp/bundle-xZ1234"
  unless (← request "arb.idealExtract" (.arr [.str root,.str "bundle-"])) ==
      .str "/test/cache/tmp/bundle-" do throw (IO.userError "temp root")
  let fields := Json.arr [.str root,.str "bundle-",.null,.str "23",.str "438",.bool true,.bool false]
  let .ok job := ArbIdealExtract.input path fields | throw (IO.userError "bundle request")
  unless job.claim.isNone && job.mask == 0o027 && job.minimum == 0o666 && job.gitIgnore &&
      !job.forceBins && ArbIdealExtract.directoryMode job.mask 0o022 == 0o750 do
    throw (IO.userError "bundle modes")
  for bad in [root,path ++ "/child",root ++ "/tmp/bundle-123",root ++ "/tmp/bundle-abc/de"] do
    let .error _ := ArbIdealExtract.input bad fields | throw (IO.userError "unexpected temporary path")
  let bytes := "bytes".toUTF8
  let hash : Integrity.Hash := ⟨.sha512,"a",""⟩
  let .ok accepted := ArbIdealExtract.authorize (some "sha512-a") bytes hash
    | throw (IO.userError "verified bundle")
  unless accepted.payload.data == bytes do throw (IO.userError "bundle contents")
  let .error bad := ArbIdealExtract.authorize (some "sha512-b") bytes hash
    | throw (IO.userError "unexpected bundle approval")
  unless bad.code == "EINTEGRITY" do throw (IO.userError "bundle mismatch")

def arbIdealEntry : IO Unit := do
  unless (← request "arb.idealEntry" (.bool true)) == .null do
    throw (IO.userError "cached builder options")
  let job ← request "arb.idealEntry" (.bool false)
  unless job.text "tracker" == "idealTree" && job.get "commands" ==
      .arr [.str "init",.str "extensions",.str "inflate",.str "requests",.str "build",.str "flags",
        .str "failures",.str "finish"] do throw (IO.userError "public ideal tree schedule")
  let .error err ← Runtime.Api.dispatch "arb.idealEntry" (.arr [.bool false])
    | throw (IO.userError "unexpected ideal tree input")
  unless err.code == "EAPIPROTOCOL" do throw (IO.userError "ideal tree input diagnostics")

def arbRebuildScope : IO Unit := do
  let rules ← request "arb.rebuildScope" .null
  let store : String → Bool := fun key => key == "store" || key == "link"
  unless Api.ArbDecision.follow store (rules.get "bucket") == .str "store" &&
      rules.get "links" == .arr [.str "preinstall",.str "prepare"] &&
      rules.get "deps" == .arr [.str "preinstall"] &&
      rules.get "after" == .arr [.str "install",.str "postinstall"] do
    throw (IO.userError "rebuild events or store priority")
  unless Api.ArbDecision.follow (· == "disabled") (rules.get "source") == .str "exclude" &&
      Api.ArbDecision.follow (· == "strict") (rules.get "strict") == .bool false do
    throw (IO.userError "workspace or strict scope")
  let .error err ← Runtime.Api.dispatch "arb.rebuildScope" (.bool false)
    | throw (IO.userError "unexpected rebuild scope input")
  unless err.code == "EAPIPROTOCOL" do throw (IO.userError "rebuild scope input diagnostics")

def arbRebuildSet : IO Unit := do
  let rules ← request "arb.rebuildSet" .null
  let marked : String → Bool := (["marked","initial","empty"].contains ·)
  let follow := Api.ArbDecision.follow
  unless follow marked (rules.get "refresh") == .bool true &&
      follow (· != "initial") (rules.get "refresh") == .bool false &&
      follow (· == "target") (rules.get "skip") == .bool true &&
      follow (· == "bin") (rules.get "include") == .bool true &&
      follow (· != "enabled") (rules.get "native") == .bool false do
    throw (IO.userError "build set discovery")
  let .error err ← Runtime.Api.dispatch "arb.rebuildSet" (.arr [])
    | throw (IO.userError "unexpected rebuild set input")
  unless err.code == "EAPIPROTOCOL" do throw (IO.userError "rebuild set input diagnostics")

def arbRebuildQueue : IO Unit := do
  let rules ← request "arb.rebuildQueue" .null
  let follow := Api.ArbDecision.follow
  unless follow (· != "all") (rules.get "allowed") == .bool false &&
      follow (· != "allowed") (rules.get "enqueue") == .bool true &&
      follow (· == "self") (rules.get "owner") == .bool true &&
      follow (· == "store") (rules.get "skip") == .bool false &&
      rules.get "links" == .arr [.str "preinstall",.str "prepare",.str "install",.str "postinstall"] do
    throw (IO.userError "rebuild review or queue policy")
  let help ← request "arb.rebuildQueue" (.arr [.str "help",.arr [.str "  x: file:./local"]])
  unless help == .str (CLI.BuildLog.lateHelp ["  x: file:./local"]) do
    throw (IO.userError "strict review details")
  let .error err ← Runtime.Api.dispatch "arb.rebuildQueue" (.arr [.str "help",.arr [.null]])
    | throw (IO.userError "unexpected rebuild queue input")
  unless err.code == "EAPIPROTOCOL" do throw (IO.userError "rebuild queue input diagnostics")

def arbBinCheck : IO Unit := do
  let rules ← request "arb.binCheck" .null
  let clean ← request "arb.binCheck" (.arr [.str "clean",.arr [
    .arr [.str "@s/a",.str "d/./cli"],.arr [.str "dir:b",.str "x:y"],
    .arr [.str "empty",.str "./"],.arr [.str "a",.str "last/"]]])
  unless clean == .obj [("a",.str "last/"),("b",.str "x:y")] &&
      Api.ArbDecision.follow (· == "top") (rules.get "required") == .bool false &&
      Api.ArbDecision.follow (· == "under") (rules.get "owned") == .bool true do
    throw (IO.userError "bin preflight")
  let .error err ← Runtime.Api.dispatch "arb.binCheck" (.arr [.str "clean",.arr [.null]])
    | throw (IO.userError "malformed bin")
  unless err.code == "EAPIPROTOCOL" do throw (IO.userError "bin check input diagnostics")

def arbBinFile : IO Unit := do
  let old := "#!example\r\nline\r\n"
  let mode ← request "arb.binFile" (.arr [.num 420,.num 18,.str old])
  unless mode == .arr [.num 493,.bool true] do
    throw (IO.userError "bin mode or first line")
  let .ok packet ← Runtime.ApiWire.dispatch "arb.repairBin" .null old.toUTF8
    | throw (IO.userError "repair protocol")
  unless packet.body == "#!example\nline\r\n".toUTF8 do
    throw (IO.userError "expected only first line to change")
  let .error err ← Runtime.Api.dispatch "arb.binFile" (.arr [.str "path",.str "a/../cli"])
    | throw (IO.userError "unsupported bin path accepted")
  unless err.code == "EUNSAFEBIN" do throw (IO.userError "bin path rejection")

def arbBinLinks : IO Unit := do
  let rules ← request "arb.binLinks" .null
  let action := rules.get "action"
  let follow := Api.ArbDecision.follow
  unless follow (fun _ => true) action == .str "skip" &&
      follow (· == "present") action == .str "conflict" &&
      follow (· != "same") action == .str "replace" &&
      follow (fun _ => false) action == .str "create" &&
      follow (· == "seen") (rules.get "reserve") == .bool false do
    throw (IO.userError "bin ownership and collision order")
  let .error err ← Runtime.Api.dispatch "arb.binLinks" (.obj [])
    | throw (IO.userError "unexpected bin links input")
  unless err.code == "EAPIPROTOCOL" do throw (IO.userError "bin link input diagnostics")

def arbReifyFailure : IO Unit := do
  let rules ← request "arb.reifyFailure" .null
  let follow := Api.ArbDecision.follow
  unless follow (· == "optional") (rules.get "observe") == .bool true &&
      follow (· == "string") (rules.get "rejection") == .bool false &&
      follow (fun _ => true) (rules.get "rejection") == .bool true &&
      rules.text "patch" == "EPATCH" &&
      (rules.get "retire").get "move" == .bool true &&
      (rules.get "delete").text "label" == "deleted" do
    throw (IO.userError "optional failure or path retirement")
  let .error err ← Runtime.Api.dispatch "arb.reifyFailure" (.arr [])
    | throw (IO.userError "unexpected failure request")
  unless err.code == "EAPIPROTOCOL" do throw (IO.userError "failure input diagnostics")

def arbRebuildScript : IO Unit := do
  let rules ← request "arb.rebuildScript" .null
  let follow := Api.ArbDecision.follow
  unless follow (· == "stored") (rules.get "skip") == .bool false &&
      follow (· != "removed") (rules.get "skip") == .bool true &&
      follow (fun _ => false) (rules.get "stdio") == .str "pipe" &&
      follow (· == "foreground") (rules.get "workers") == .num 1 do
    throw (IO.userError "lifecycle skip or foreground mode")
  for dev in [true,false] do
    let data ← request "arb.rebuildScript" (.arr [.bool false,.bool dev,.bool true,.bool true])
    unless data.text "npm_package_peer" == "1" &&
        data.text "npm_package_dev_optional" == (if dev then "" else "1") do
      throw (IO.userError "lifecycle environment flags")
  let .error err ← Runtime.Api.dispatch "arb.rebuildScript" (.arr [.bool false])
    | throw (IO.userError "unexpected script request")
  unless err.code == "EAPIPROTOCOL" do throw (IO.userError "script input diagnostics")

def arbIsolatedGraph : IO Unit := do
  let rules ← request "arb.isolatedGraph" .null
  let follow := Api.ArbDecision.follow
  unless follow (· == "workspace") (rules.get "owners") == .bool true &&
      follow (· == "optional") (rules.get "omit") == .bool false &&
      follow (fun k => k == "peer" || k == "noPeer") (rules.get "omit") == .bool true &&
      follow (fun _ => true) (rules.get "discover") == .str "local" &&
      follow (· != "local") (rules.get "discover") == .str "external" &&
      follow (· != "targetOutside") (rules.get "discover") == .str "skip" &&
      rules.get "groups" == .arr [.str "externalDependencies",.str "localDependencies",
        .str "externalOptionalDependencies"] do
    throw (IO.userError "linked installation dependency selection")
  let .error err ← Runtime.Api.dispatch "arb.isolatedGraph" (.arr [])
    | throw (IO.userError "unexpected graph request")
  unless err.code == "EAPIPROTOCOL" do throw (IO.userError "graph input diagnostics")

def arbIsolatedKey : IO Unit := do
  let child := fun (name : String) (edges : List String) =>
    Json.arr [.str name,.str "1",.str "local",.null,.arr (edges.map Json.str)]
  let text ← request "arb.isolatedKey" (.arr [.str "text",.arr [
    child "root" ["2","1"], child "a" ["2"], child "b" ["0","1"]]])
  unless text == .str "root@1->b@1->a@1::local,root@1->b@1::local,root@1::local" do
    throw (IO.userError "linked key first visits and sorting")
  let name ← request "arb.isolatedKey" (.arr [.str "key",.str "x",.str "1",.bool true,
    .str "AAAAAAAAAAAAAAAAAAAAAA=="])
  unless name == .str "x@1-AAAAAAAAAAAAAAAAAAAAAA+patch" do
    throw (IO.userError "linked key patch suffix")
  for invalid in [Json.arr [.str "text",.arr [child "root" ["1"]]],
      .arr [.str "text",.arr [child "root" [],child "other" []]],
      .arr [.str "key",.str "a",.str "1",.bool false,.str "AA=="]] do
    let .error err ← Runtime.Api.dispatch "arb.isolatedKey" invalid
      | throw (IO.userError "unexpected linked key success")
    unless err.code == "EAPIPROTOCOL" do throw (IO.userError "linked key diagnostics")

def arbIsolatedTree : IO Unit := do
  let rules ← request "arb.isolatedTree" .null
  unless Api.ArbDecision.follow (· == "project") (rules.get "owner") == .str "root" &&
      Api.ArbDecision.follow (· == "listed") (rules.get "bundle") == .bool false do
    throw (IO.userError "linked group owner or missing bundle")
  let ws ← request "arb.isolatedTree" (.arr [.str "member",.bool false,.str "ws",.str "@g/demo"])
  let store ← request "arb.isolatedTree" (.arr [.str "store",.str "sample@1-tag",.str "sample"])
  unless ws == .arr [.str "ws/node_modules/@g/demo",.bool true] &&
      store == .arr [.str "node_modules/.store/sample@1-tag/node_modules",
        .str "node_modules/.store/sample@1-tag/node_modules/sample",
        .str "file:.store/sample@1-tag/node_modules/sample"] do
    throw (IO.userError "linked workspace and store paths")
  let .error err ← Runtime.Api.dispatch "arb.isolatedTree" (.arr [.str "member",.str "wrong"])
    | throw (IO.userError "unexpected linked tree request")
  unless err.code == "EAPIPROTOCOL" do throw (IO.userError "linked tree diagnostics")

def arbReifyTrees : IO Unit := do
  let rules ← request "arb.reifyTrees" .null
  let follow := Api.ArbDecision.follow
  unless follow (fun _ => true) (rules.get "schedule") == .str "ideal" &&
      follow (· == "global") (rules.get "schedule") == .str "serial" &&
      follow (fun _ => false) (rules.get "schedule") == .str "concurrent" &&
      follow (· == "nested") (rules.get "keep") == .bool true &&
      follow (fun _ => false) (rules.get "keep") == .bool false &&
      follow (· == "include") (rules.get "includeRoot") == .bool false &&
      follow (· == "disabled") (rules.get "includeRoot") == .bool true do
    throw (IO.userError "installation tree ordering and diff filters")
  let .error err ← Runtime.Api.dispatch "arb.reifyTrees" (.str "load")
    | throw (IO.userError "unexpected reify trees input")
  unless err.code == "EAPIPROTOCOL" do throw (IO.userError "reify trees diagnostics")

def arbReifyLinked : IO Unit := do
  let rules ← request "arb.reifyLinked" .null
  let follow := Api.ArbDecision.follow
  unless follow (· != "link") (rules.get "redirect") == .bool false &&
      follow (fun k => ["link","store","missing"].contains k) (rules.get "exclude") == .bool true &&
      follow (· == "mismatch") (rules.get "exclude") == .bool false do
    throw (IO.userError "linked comparison tree paths")
  let parent := "node_modules/.store/@g/item@1"
  for (suffix,expected) in [("/node_modules/pkg",Json.str parent),
      ("/node_modules/pkg/.store/unclosed",.str parent),
      ("/node_modules/.store/next/node_modules/dep",.str (parent ++ "/node_modules/.store/next")),
      ("/node_modules",.null),("line\nbreak/node_modules/item",.null)] do
    unless (← request "arb.reifyLinked" (.str (parent ++ suffix))) == expected do
      throw (IO.userError "hidden container detection")
  let .error err ← Runtime.Api.dispatch "arb.reifyLinked" (.arr [])
    | throw (IO.userError "unexpected linked metadata request")
  unless err.code == "EAPIPROTOCOL" do throw (IO.userError "linked metadata diagnostics")

def arbReifyFinish : IO Unit := do
  let rules ← request "arb.reifyFinish" .null
  let follow := Api.ArbDecision.follow
  unless follow (· == "selected") (rules.get "action") == .str "keep" &&
      follow (fun _ => false) (rules.get "action") == .str "detach" &&
      follow (· == "present") (rules.get "action") == .str "restore" &&
      follow (· != "selected") (rules.get "action") == .str "target" &&
      follow (· != "enabled") (rules.get "hooks") == .bool false &&
      follow (fun _ => true) (rules.get "hooks") == .bool true &&
      follow (· == "write") (rules.get "cache") == .bool false do
    throw (IO.userError "reify publication and lifecycle event selection")
  let .error err ← Runtime.Api.dispatch "arb.reifyFinish" (.arr [])
    | throw (IO.userError "unexpected publication input")
  unless err.code == "EAPIPROTOCOL" do throw (IO.userError "publication diagnostics")

def arbReifySave : IO Unit := do
  let rules ← request "arb.reifySave" .null
  let follow := Api.ArbDecision.follow
  unless follow (· != "mutable") (rules.get "direct") == .bool false &&
      follow (· == "declared") (rules.get "mirror") == .bool false &&
      follow (fun k => k == "declared" || k == "local") (rules.get "mirror") == .bool true &&
      follow (· != "write") (rules.get "proceed") == .bool false do
    throw (IO.userError "reify save selection and field synchronization")
  for all in [false,true] do
    for added in [false,true] do
      for named in [false,true] do
        let read := fun key => match key with
          | "all" => all
          | "added" => added
          | "named" => named
          | _ => false
        let steps := (follow read (rules.get "requests")).get "steps"
        let expected : List Json := if all then [.str "all"] else
          [if added then .str "added" else .null,
           if named then .str "named" else .null, .str "explicit"]
        unless steps.items.map (follow read) == expected do
          throw (IO.userError s!"reify save request groups {all} {added} {named}")
  let pinned ← request "arb.reifySave" (.arr [.str "exact",.str "=1.2.3",.str "1.2.3"])
  let keep ← request "arb.reifySave" (.arr [.str "registry",.str "^",.str "1.2.3",.str "1.2.x",
    .str "a",.str "b",.bool true])
  unless pinned == .bool true && keep == .str "npm:b@1.2.x" do
    throw (IO.userError "reify save exact version and bounded alias")
  let .error err ← Runtime.Api.dispatch "arb.reifySave"
      (.arr [.str "intersects",.str "1",.str "invalid"])
    | throw (IO.userError "invalid peer range accepted when saving")
  unless err.name == "TypeError" && err.message == "Invalid comparator: invalid" do
    throw (IO.userError "save peer range error")

def arbReifyRetire : IO Unit := do
  let rules ← request "arb.reifyRetire" .null
  let follow := Api.ArbDecision.follow
  unless follow (· == "change") (rules.get "retire") == .bool true &&
      follow (· == "remove") (rules.get "retire") == .bool true &&
      follow (· == "add") (rules.get "retire") == .bool false &&
      follow (fun _ => false) (rules.get "outcome") == .str "original" do
    throw (IO.userError "shallow retirement scope")
  let msg ← request "arb.reifyRetire" (.arr [.arr [.str "first",.str "busy"],
    .arr [.str "second",.str "missing"]])
  unless msg == .str ("Failed to restore the previous installation:\n  first: busy\n" ++
      "  second: missing\nFix these errors, then run the install again to repair node_modules.") do
    throw (IO.userError "rollback error order")
  let .error err ← Runtime.Api.dispatch "arb.reifyRetire" (.arr [.arr [.str "partial"]])
    | throw (IO.userError "malformed rollback message accepted")
  unless err.code == "EAPIPROTOCOL" do throw (IO.userError "rollback diagnostics")

def arbReifyPath : IO Unit := do
  let rules ← request "arb.reifyPath" .null
  let follow := Api.ArbDecision.follow
  unless follow (· == "missing") (rules.get "retry") == .str "again" &&
      follow (fun _ => true) (rules.get "retry") == .str "ignore" &&
      follow (· == "nonempty") (rules.get "retry") == .str "replace" &&
      follow (fun _ => false) (rules.get "retry") == .str "throw" do
    throw (IO.userError "rename failure decisions")
  let creation := rules.get "creation"
  unless follow (· == "created") creation == .str "continue" &&
      follow (fun _ => true) creation == .str "record" &&
      follow (· == "exists") creation == .str "blocked" &&
      follow (· != "created") creation == .str "continue" &&
      follow (fun _ => false) creation == .str "throw" do
    throw (IO.userError "concurrent directory creation and rollback ownership")
  let src := "ws/node_modules/@org/pkg"
  let move := fun dst => Json.arr [.str "pair",.str src,.str dst]
  let ok ← request "arb.reifyPath" (move "ws/node_modules/@org/pkg-old")
  unless ok == .null do throw (IO.userError "scoped rename")
  for dst in [src,"ws/node_modules/@org",src ++ "/lib","other","../node_modules/test"] do
    let .error err ← Runtime.Api.dispatch "arb.reifyPath" (move dst)
      | throw (IO.userError "overlapping or out-of-scope rename accepted")
    unless err.code == "EUNSAFEPATH" do throw (IO.userError "rename path diagnostics")

def arbReifySparse : IO Unit := do
  let rules ← request "arb.reifySparse" .null
  let follow := Api.ArbDecision.follow
  unless follow (· != "new") (rules.get "leaf") == .bool false &&
      follow (· != "add") (rules.get "leaf") == .bool true &&
      follow (· != "ordinary") (rules.get "leaf") == .bool false &&
      follow (· == "failed") (rules.get "cleanup") == .bool false do
    throw (IO.userError "sparse leaf and recovery selection")
  let order ← request "arb.reifySparse"
    (.arr [.str "links",.arr [.str "a",.str "😀",.str "ab",.str "deep"]])
  let parts ← request "arb.reifySparse" (.arr [.str "path",.str "node_modules/@scope/name"])
  unless order == .arr [.str "deep",.str "😀",.str "ab",.str "a"] &&
      parts == .arr [.str "node_modules",.str "@scope",.str "name"] do
    throw (IO.userError "sparse directory components and UTF-16 ordering")
  let .error err ← Runtime.Api.dispatch "arb.reifySparse" (.arr [.str "path",.str "node_modules/../pkg"])
    | throw (IO.userError "invalid sparse directory accepted")
  unless err.code == "EUNSAFEPATH" do throw (IO.userError "sparse directory diagnostics")

def arbReifyLink : IO Unit := do
  let rules ← request "arb.reifyLink" .null
  let follow := Api.ArbDecision.follow
  unless follow (· != "local") (rules.get "route") == .str "relative" &&
      follow (· != "file") (rules.get "route") == .str "stored" &&
      follow (fun _ => true) (rules.get "route") == .str "override" &&
      follow (· != "fresh") (rules.get "save") == .bool false do
    throw (IO.userError "link target and prior retirement policy")
  let path ← request "arb.reifyLink"
    (.arr [.str "override",.str "/app/node_modules/@s",.str "/app",.str "packages/a"])
  unless path == .str "../../packages/a" do throw (IO.userError "scoped override target")
  let slot ← request "arb.reifyLink"
    (.arr [.str "slot",.str "node_modules/.store/pkg/node_modules/@s/dep"])
  unless slot == .null do throw (IO.userError "store link destination")
  for bad in ["node_modules/deep/path","ws/node_modules/.cache","node_modules/@scope"] do
    let .error err ← Runtime.Api.dispatch "arb.reifyLink" (.arr [.str "slot",.str bad])
      | throw (IO.userError "non-package link accepted")
    unless err.code == "EUNSAFEPATH" do throw (IO.userError "link path diagnostics")

def arbReifyPatch : IO Unit := do
  let rules ← request "arb.reifyPatch" .null
  let follow := Api.ArbDecision.follow
  unless follow (· == "ignore") (rules.get "action") == .str "clear" &&
      follow (· != "internal") (rules.get "action") == .str "reject" &&
      follow (fun _ => true) (rules.get "action") == .str "throw" do
    throw (IO.userError "post-extraction patch policy")
  let pair := fun expected => Json.arr [.str "verify",.str "a",.str "a.patch",expected,.str "recorded"]
  let same ← request "arb.reifyPatch" (pair (.str "recorded"))
  unless same == .null do throw (IO.userError "registered patch identity")
  for expected in [Json.null,.str "different"] do
    let .error err ← Runtime.Api.dispatch "arb.reifyPatch" (pair expected)
      | throw (IO.userError "patch mismatch not reported")
    unless err.code == "EPATCHINTEGRITY" && err.details ==
        [("path",.str "a.patch"),("node",.str "a")] do
      throw (IO.userError "patch mismatch details")

def arbReifyContents : IO Unit := do
  let call := request "arb.reifyContents"
  let scopes := Json.arr [.arr [.str "x"],.arr [.str "x",.str "@s/y"],.arr [.str "@s/y"]]
  let found ← call (.arr [.str "locate",.arr [.str "x",.str "z",.str "@s/y"],scopes])
  unless found == .arr [.num 0,.null,.num 1] do
    throw (IO.userError "closest bundled copy")
  let rows ← call (.arr [.str "entries",.arr [.arr [.str "node_modules",.bool true],
    .arr [.str "node_modules",.bool false],.arr [.str "lib",.bool true]]])
  unless rows == .arr [.str "node_modules",.str "lib"] do
    throw (IO.userError "depth-one dependency exclusion")
  let bins ← call (.arr [.str "bins",.arr [.str "run"]])
  unless bins == .arr [.str "run",.str "run.cmd",.str "run.ps1"] do
    throw (IO.userError "bin candidates")
  for bad in ["/bad","..","a/b",".GiT"] do
    let .error err ← Runtime.Api.dispatch "arb.reifyContents" (.arr [.str "bins",.arr [.str bad]])
      | throw (IO.userError "invalid bin accepted")
    unless err.code == "EUNSAFEPATH" do throw (IO.userError "unexpected bin error")

def arbReifyExtract : IO Unit := do
  let slot := "work/node_modules/@s/demo"
  let clean := fun (names : List String) =>
    Json.arr [.str "clean",.str slot,.arr (names.map Json.str)]
  let decisions ← request "arb.reifyExtract" (clean ["work/node_modules/.bin/tool",slot ++ "/lib",
    slot ++ "/node_modules/dep",slot ++ "/node_modules/@other/dep",
    slot ++ "/node_modules/.bin/run",slot ++ "/node_modules"])
  unless decisions == .arr [.bool false,.bool true,.bool true,.bool true,.bool false,.bool false] do
    throw (IO.userError "recursive and single package entries")
  let target := fun dir cache => Json.arr [.str "target",.str slot,.str dir,.str cache]
  let _ ← request "arb.reifyExtract" (target "/app/a" "/app/another")
  let shared := fun slot => Json.arr [.str "project",.str slot,.str ("/app/" ++ slot),.str "/app",.str "/app"]
  for name in [slot, "node_modules/dep", "node_modules/.store/a/node_modules/@team/name",
      "tmp2/node_modules/dep", "lib/content-v2/node_modules/x"] do
    let _ ← request "arb.reifyExtract" (shared name)
  for part in ["tmp", "content-v2", "index-v5", "..", ".git"] do
    let .error err ← Runtime.Api.dispatch "arb.reifyExtract" (shared (part ++ "/" ++ slot))
      | throw (IO.userError "overlapping cache directory")
    unless err.code == "EUNSAFEPATH" do throw (IO.userError "project cache diagnostic")
  for invalid in [target "/app/a" "/app/a/tmp",target "/app/a" "/app",
    clean [slot ++ "/lib",slot ++ "/../other"],clean ["work/node_modules/.bin/a/b"],
    clean ["work/node_modules/sibling"],clean [slot ++ "/node_modules/.bin"]] do
    let .error err ← Runtime.Api.dispatch "arb.reifyExtract" invalid
      | throw (IO.userError "unexpected package extraction clearance")
    unless err.code == "EUNSAFEPATH" do throw (IO.userError "package target error")

def arbReifyNode : IO Unit := do
  let rules ← request "arb.reifyNode" .null
  let select := fun read => Api.ArbDecision.follow read (rules.get "select")
  unless select (· == "specified") == .str "damaged" &&
      select (· != "specified") == .str "package" &&
      select (fun _ => true) == .str "resolved" &&
      select (· == "version") == .str "damaged" do
    throw (IO.userError "reify node source")
  let valid := Api.ArbDecision.follow (· != "root") (rules.get "root")
  let bad := Api.ArbDecision.follow (· != "valid") (rules.get "root")
  unless valid == .bool true && bad == .bool false do
    throw (IO.userError "reify request root eligibility")
  let spec ← request "arb.reifyNode" (.arr [.str "spec",.str "@s/alias",.str "file:/tmp/f.tgz"])
  unless spec == .str "@s/alias@file:/tmp/f.tgz" do throw (IO.userError "resolved reify name")

def arbReifyUnpack : IO Unit := do
  let rules ← request "arb.reifyUnpack" .null
  let needed := fun read => Api.ArbDecision.follow read (rules.get "needed")
  unless needed (· != "ordinary") == .bool true &&
      needed (· != "missing") == .bool true &&
      needed (· != "fresh") == .bool false &&
      needed (· != "child") == .bool false &&
      needed (fun key => !["missing","ordinary"].contains key) == .bool false do
    throw (IO.userError "bundle delivery selection")
  unless Api.ArbDecision.follow (· == "add") (rules.get "write") == .bool true &&
      Api.ArbDecision.follow (· == "remove") (rules.get "write") == .bool false do
    throw (IO.userError "unchanged and removed nodes")

def arbReifyBundles : IO Unit := do
  let rules ← request "arb.reifyBundles" .null
  let action := fun read => Api.ArbDecision.follow read (rules.get "phase")
  unless action (· == "past") == .str "prune" &&
      action (fun _ => true) == .str "finish" &&
      action (· == "work") == .str "load" &&
      action (fun _ => false) == .str "advance" do
    throw (IO.userError "bundle descent, empty level and pruning")
  for key in ["attached","nonRoot","keep"] do
    unless Api.ArbDecision.follow (· != key) (rules.get "active") == .bool false do
      throw (IO.userError "inactive bundle")
  let .ok kept := Api.ArbGather.plan (.arr [.str "prune",.arr [.num 1,.num 2,.num 3],
    .arr [.arr [.num 1,.num 0],.arr [.num 3,.num 1]]]) | throw (IO.userError "outside user")
  unless kept == .arr [.bool true,.arr [.num 2]] do throw (IO.userError "shadowed dependency")

def arbReifyRestore : IO Unit := do
  let rules ← request "arb.reifyRestore" .null
  let mode := fun read => Api.ArbDecision.follow read (rules.get "mode")
  unless mode (fun _ => true) == .str "link" &&
      mode (· != "link") == .str "skip" &&
      mode (· == "bundled") == .str "move" &&
      mode (fun _ => false) == .str "move" do
    throw (IO.userError "unchanged child selection")
  let args := fun suffix => Json.arr [.str "child",.str "node_modules/a",
    .str "node_modules/.a-old",.str suffix]
  unless (← request "arb.reifyRestore" (args "node_modules/@s/x")) ==
      .str "node_modules/.a-old/node_modules/@s/x" do
    throw (IO.userError "unchanged scoped child")
  for path in ["", "../x","node_modules/@s","node_modules/dep/../other","lib","node_modules/.bin"] do
    let .error err ← Runtime.Api.dispatch "arb.reifyRestore" (args path)
      | throw (IO.userError "unsafe unchanged child")
    unless err.code == "EUNSAFEPATH" do throw (IO.userError "unchanged child diagnostics")

def arbReifyBuild : IO Unit := do
  let rules ← request "arb.reifyBuild" .null
  let follow := Api.ArbDecision.follow
  unless rules.get "actions" == .arr [.str "ADD",.str "CHANGE"] &&
      follow (· == "add") (rules.get "write") == .bool true &&
      follow (· == "remove") (rules.get "write") == .bool false &&
      rules.get "optional" == .bool true do
    throw (IO.userError "rebuild child selection")
  for (keys,expected) in [(["link","direct","active"],true),(["link","top"],true),
      (["direct","active","top"],false),(["link","direct"],false),([],false)] do
    unless follow keys.contains (rules.get "managed") == .bool expected do
      throw (IO.userError "project managed links")
  let .error err ← Runtime.Api.dispatch "arb.reifyBuild" (.arr [])
    | throw (IO.userError "unrecognized build request")
  unless err.code == "EAPIPROTOCOL" do throw (IO.userError "build diagnostics")

def arbReifyTrash : IO Unit := do
  let rules ← request "arb.reifyTrash" .null
  unless Api.ArbDecision.follow (· == "failed") (rules.get "warn") == .bool true do
    throw (IO.userError "trash warning")
  let args := fun a b => Json.arr [.str ("node_modules/" ++ a), .str ("node_modules/" ++ b)]
  for (a,b,expected) in [("dep","dep",true),("@s/name","@s/.name-old",true),
      (".bin/go",".bin/go",false),(".bin/go",".bin/.go-old",false)] do
    unless (← request "arb.reifyTrash" (args a b)) == .bool expected do
      throw (IO.userError "retired package or shim")
  for (a,b) in [("dep","other"),("@s/foo","@q/.foo-old"),(".bin",".bin"),
      ("a/b","a/b"),(".bin/a/b",".bin/a/b"),("dep","../.moved")] do
    let .error err ← Runtime.Api.dispatch "arb.reifyTrash" (args a b)
      | throw (IO.userError "unexpected trash path")
    unless err.code == "EUNSAFEPATH" do throw (IO.userError "trash path diagnostics")

  let moved := fun name => Json.arr [.str "obstacle",.str "node_modules/@s",.str name]
  unless (← request "arb.reifyTrash" (moved "node_modules/.@s-previous")) == .bool false do
    throw (IO.userError "only unlink old scope files")
  for path in ["node_modules/@s", "node_modules/sibling", "ws/node_modules/.old"] do
    let .error err ← Runtime.Api.dispatch "arb.reifyTrash" (moved path)
      | throw (IO.userError "unexpected sparse obstacle")
    unless err.code == "EUNSAFEPATH" do throw (IO.userError "moved file diagnostics")

def arbReifySweep : IO Unit := do
  let rules ← request "arb.reifySweep" .null
  let action := fun read => Api.ArbDecision.follow read (rules.get "mode")
  unless action (· != "linked") == .str "stale" &&
      action (· != "install") == .str "skip" &&
      action (fun _ => true) == .str "linked" do
    throw (IO.userError "linked cleanup mode")
  let ask := fun xs => request "arb.reifySweep" (.arr xs)
  let strings := fun xs => Json.arr (List.map Json.str xs)
  let root := "node_modules"
  let ws := "packages/one/node_modules"
  unless (← ask [.str "dirs",.bool true,strings [root,ws],strings [ws,"new/node_modules"]]) ==
      strings [ws,"new/node_modules"] do
    throw (IO.userError "workspace after removing last dependency")
  unless (← ask [.str "key",.str "node_modules\\.store\\@s\\dep@1\\node_modules\\@s\\dep"]) ==
      .str "@s/dep@1" do throw (IO.userError "scoped store keys")
  let rows := Json.arr [.arr [.str "one",.bool true],.arr [.str "two",.bool false],
    .arr [.str "link",.str "../target"],.arr [.str "ext",.str "../../target"]]
  unless (← ask [.str "entries",.str "/repo",.str root,.arr [],rows]) == strings ["one","link"] do
    throw (IO.userError "top-level ownership")
  let bins := Json.arr [.arr [.str "cmd.cmd",.bool true],.arr [.str "cmd.ps1",.bool false],
    .arr [.str "other",.bool true]]
  unless (← ask [.str "bins",strings ["cmd"],bins]) == strings ["cmd.ps1","other"] do
    throw (IO.userError "bin liveness")
  let .error err ← Runtime.Api.dispatch "arb.reifySweep"
    (.arr [.str "dirs",.bool true,.arr [],strings ["../node_modules"]])
    | throw (IO.userError "outside directory accepted")
  unless err.code == "EUNSAFEPATH" do throw (IO.userError "directory diagnostic")

def arbReifyPackages : IO Unit := do
  let rules ← request "arb.reifyPackages" .null
  let mode := fun read => Api.ArbDecision.follow read (rules.get "mode")
  unless mode (fun _ => true) == .str "skip" && mode (· == "only") == .str "report" &&
      mode (fun _ => false) == .str "write" do throw (IO.userError "installation write modes")
  let steps := (rules.get "steps").items
  unless steps.map (fun row => row.items.head?) ==
      ["retireShallowNodes","createSparseTree","loadBundlesAndUpdateTrees","submitQuickAudit",
        "unpackNewModules","moveBackRetiredUnchanged","build","removeTrash"].map (some ∘ Json.str) &&
      steps[6]? == some (.arr [.str "build",.str "rollbackMoveBackRetiredUnchanged"]) &&
      steps.getLast? == some (.arr [.str "removeTrash",.null]) do
    throw (IO.userError "installation order and rollback boundary")
  let .error err ← Runtime.Api.dispatch "arb.reifyPackages" (.bool true)
    | throw (IO.userError "unexpected reification request")
  unless err.code == "EAPIPROTOCOL" do throw (IO.userError "reification diagnostic")

def arbReportInventory : IO Unit := do
  let rules ← request "arb.reportInventory" .null
  let takeNode := fun read => Api.ArbDecision.follow read (rules.get "take")
  unless takeNode (· != "member") == .bool false &&
      takeNode (fun k => !["filter","member","kept"].contains k) == .bool true &&
      takeNode (· != "ordinary") == .bool false &&
      Api.ArbDecision.follow (· == "offline") (rules.get "skip") == .bool true do
    throw (IO.userError "dependency inventory scope")
  let versions ← request "arb.reportInventory"
    (.arr [.str "versions",.arr [.str "2",.str "1",.str "2",.str "3",.str "1"]])
  unless versions == .arr [.str "2",.str "1",.str "3"] do
    throw (IO.userError "distinct versions preserve order")
  let counts ← request "arb.reportInventory" (.arr [.str "counts",.num 2,
    .arr [.arr [.bool false,.bool false,.bool false,.bool false],
      .arr [.bool true,.bool true,.bool true,.bool false]]])
  unless counts == Audit.dependencies [{},{dev := true,optional := true,peer := true}] do
    throw (IO.userError "overlapping inventory flags")
  let .error err ← Runtime.Api.dispatch "arb.reportInventory" (.arr [.str "versions",.arr [.num 1]])
    | throw (IO.userError "invalid version list accepted")
  unless err.code == "EAPIPROTOCOL" do throw (IO.userError "inventory diagnostic")

def arbReifyEntry : IO Unit := do
  let rules ← request "arb.reifyEntry" .null
  let choose := fun (keys : List String) field => Api.ArbDecision.follow keys.contains (rules.get field)
  unless choose ["linked"] "linked" == .bool false &&
      choose ["local","linked"] "linked" == .bool true &&
      choose ["global","only"] "conflict" == .bool true &&
      choose ["write"] "prepare" == .bool false &&
      choose ["stashed"] "original" == .bool true do
    throw (IO.userError "isolated installation and logical inventory selection")
  unless rules.get "code" == .str "ESHRINKWRAPGLOBAL" &&
      rules.get "message" == .str Install.Command.globalLock.message do
    throw (IO.userError "shared lock-only conflict")
  let .error err ← Runtime.Api.dispatch "arb.reifyEntry" (.arr [])
    | throw (IO.userError "invalid reify options accepted")
  unless err.code == "EAPIPROTOCOL" do throw (IO.userError "reify options diagnostic")

def arbReportRequest : IO Unit := do
  let rules ← request "arb.reportRequest" .null
  let follow := Api.ArbDecision.follow
  unless follow (fun _ => false) (rules.get "send") == .bool false &&
      follow (· == "configured") (rules.get "address") == .str "auditRegistry" &&
      follow (· == "items") (rules.get "address") == .str "registry" &&
      follow (· == "present") (rules.get "populate") == .bool true &&
      rules.get "path" == .str Audit.Bulk.endpoint &&
      rules.get "method" == .str "POST" && rules.get "gzip" == .bool true do
    throw (IO.userError "inventory dispatch and empty response")
  let .error err ← Runtime.Api.dispatch "arb.reportRequest" (.arr [.str "path"])
    | throw (IO.userError "unexpected report path override")
  unless err.code == "EAPIPROTOCOL" do throw (IO.userError "report request diagnostic")

def arbReportItem : IO Unit := do
  let rules ← request "arb.reportItem" .null
  let follow := Api.ArbDecision.follow
  unless follow (· == "workspace") (rules.get "direct") == .bool true &&
      follow (· == "member") (rules.get "known") == .str "yes" &&
      follow (· == "simple") (rules.get "cached") == .bool false &&
      follow (· != "different") (rules.get "propagate") == .bool false do
    throw (IO.userError "report item decision tree")
  let call := fun args => request "arb.reportItem" (.arr args)
  let sorted ← call [.str "simplify",.arr [.str "2.0.0",.str "1.0.0+z",.str "1.0.0+a"],.str "*"]
  unless sorted == .arr [.arr [.str "1.0.0+z",.str "1.0.0+a",.str "2.0.0"],.str "*"] &&
      (← call [.str "spec",.str "npm:pkg@^1"]) == .str "^1" &&
      (← call [.str "spec",.str "file:./local"]) == .null &&
      (← call [.str "test",.str "^1",.str "<1.1.0",.arr [.str "1.4.0"]]) == .bool false &&
      (← call [.str "test",.str "*",.str "^1",.arr []]) == .bool true do
    throw (IO.userError "stable release ordering, aliases and permitted versions")
  let .error err ← Runtime.Api.dispatch "arb.reportItem"
    (.arr [.str "simplify",.arr [.str "first",.str "second"],.str "*"])
    | throw (IO.userError "invalid release accepted")
  unless err.name == "TypeError" && err.message == "Invalid Version: second" do
    throw (IO.userError "invalid version comparator order")

def arbReportChoice : IO Unit := do
  let rules ← request "arb.reportChoice" .null
  let follow := Api.ArbDecision.follow
  unless follow (fun _ => false) (rules.get "route") == .str "normal" &&
      follow (· == "restricted") (rules.get "route") == .str "never" &&
      follow (fun _ => true) (rules.get "route") == .str "choose" &&
      follow (· == "cutoff") (rules.get "limited") == .bool false &&
      follow (· == "avoid") (rules.get "blocked") == .bool true do
    throw (IO.userError "report version selection")
  let ver := fun v => (v,Json.obj [("name",.str "demo"),("version",.str v)])
  let doc := Json.obj [("name",.str "demo"),("versions",.obj [ver "1.0.0",ver "2.0.0"])]
  let force := fun s => request "arb.reportChoice"
    (.arr [.str "force",doc,.str "^1",.str s,.obj []])
  let .arr [.bool true,_,pkg] ← force "^1" | throw (IO.userError "missing forced resolution")
  unless pkg.get "version" == .str "2.0.0" && pkg.get "_isSemVerMajor" == .bool true do
    throw (IO.userError "cross-major report choice")
  let .arr [.bool false,_,_] ← force "*" | throw (IO.userError "accepted excluded version")
  let .error err ← Runtime.Api.dispatch "arb.reportChoice" (.arr [.str "other",doc,.str "*",.str "",.obj []])
    | throw (IO.userError "accepted unknown selection stage")
  unless err.code == "EAPIPROTOCOL" do throw (IO.userError "invalid stage diagnostic")

def arbReportGraph : IO Unit := do
  let rules ← request "arb.reportGraph" .null
  let follow := Api.ArbDecision.follow
  unless follow (· != "fresh") (rules.get "expand") == .bool false &&
      follow (fun _ => true) (rules.get "expand") == .bool true &&
      follow (· == "parent") (rules.get "top") == .bool false &&
      follow (· == "normal") (rules.get "track") == .str "window" &&
      follow (· == "empty") (rules.get "close") == .str "drop" &&
      (← request "arb.reportGraph" (.arr [.str "@team/demo",.str ">=1"])) == .str "@team/demo@>=1" do
    throw (IO.userError "report expansion, tracking and scope keys")
  let .error err ← Runtime.Api.dispatch "arb.reportGraph" (.arr [.str "name",.null])
    | throw (IO.userError "invalid report key accepted")
  unless err.code == "EAPIPROTOCOL" do throw (IO.userError "invalid report key diagnostic")

def arbReportRange : IO Unit := do
  let input := Json.obj [("name",.str "demo"),("vulnerable_versions",.str "1.0.0")]
  let pack := Json.obj [("name",.str "demo"),
    ("versions",.obj [("2.0.0",.obj []),("1.0.0",.obj [])])]
  let load := fun doc => Json.arr [.str "load",.str "demo",.str "id",input,doc,.obj [],.null]
  let .arr [row,feed,_] ← request "arb.reportRange" (load pack)
    | throw (IO.userError "missing version record")
  unless row.get "versions" == .arr [.str "1.0.0",.str "2.0.0"] &&
      row.get "vulnerableVersions" == .arr [.str "1.0.0"] &&
      feed == .arr [.str "demo",.str "1.0.0",.arr [.str "2.0.0"],.bool true] do
    throw (IO.userError "direct record and permitted versions")
  let check := fun s => request "arb.reportRange"
    (.arr [.str "test",feed,.str "",.str "4.0.0",.null,.str s])
  unless (← check "^1") == .bool true && (← check "*") == .bool false do
    throw (IO.userError "dependent versions and fallback specs")
  let .error err ← Runtime.Api.dispatch "arb.reportRange" (load (.obj [("name",.str "other")]))
    | throw (IO.userError "accepted mismatched package record")
  unless err.message == "loading from incorrect packument" && err.details == [("updated",.bool false)] do
    throw (IO.userError "package mismatch diagnostic")

def arbReportCache : IO Unit := do
  let key ← request "arb.reportCache" (.arr [.str "@team/demo",.str "a/b=="])
  unless key == .str (Audit.Advisory.cacheKey "@team/demo" "a/b==") do
    throw (IO.userError "report key")
  let data := (Json.obj [("name",.str "demo"),("id",.str "key"),("text",.str "包🍎")]).render
  let .ok j := Api.ArbReportCache.job "/cache" "demo" "key" (.str data)
    | throw (IO.userError "refused a valid cache job")
  unless j.root == "/cache" && j.text == some data && j.key == Audit.Advisory.cacheKey "demo" "key" do
    throw (IO.userError "cache job kept wrong data")
  for input in [Json.null,.arr [.str "/",.str "demo",.str "key",.null],
      .arr [.str "/cache",.str "other",.str "key",.str data]] do
    let .error err ← Runtime.Api.dispatch "arb.reportFile" input
      | throw (IO.userError "invalid report cache operation accepted")
    unless err.code == "EAPIPROTOCOL" do throw (IO.userError "cache diagnostic")

def arbReportCalculator : IO Unit := do
  let call := fun args => request "arb.reportCalculator" (.arr args)
  let times ← call [.str "times",.str "demo",.str "42",.str "entry"]
  unless (← call [.str "start",.bool true]) == .arr [.str "memo"] &&
      (← call [.str "start",.bool false]) == .arr [.str "cache:get",.str "packument",.str "load"] &&
      (← call [.str "finish",.bool false]) == .arr [.str "finish"] &&
      (← call [.str "finish",.bool true]) == .arr [.str "cache:put",.str "finish"] &&
      times.get "load" == .str ("metavuln:load:" ++ Audit.Advisory.cacheKey "demo" "42") &&
      times.get "write" == .str ("metavuln:cache:put:" ++ Audit.Advisory.cacheKey "demo" "entry") do
    throw (IO.userError "memoized report calculation")
  let .error err ← Runtime.Api.dispatch "arb.reportCalculator" (.arr [.str "finish",.str "true"])
    | throw (IO.userError "accepted invalid cache signal")
  unless err.code == "EAPIPROTOCOL" do throw (IO.userError "invalid cache signal diagnostic")

def arbDedupe : IO Unit := do
  let names := ["z","a","one","a","z","a","@s/b","@s/b"]
  unless Install.Command.duplicateNames names == ["z","a","@s/b"] &&
      (Install.Command.duplicateNames ["a","A"]).isEmpty do
    throw (IO.userError "duplicate names out of inventory order")
  let output ← request "arb.dedupe" (.arr [.num 0,.num 1,.num 2,.num 3,.num 4294967295])
  unless output.get "preferDedupe" == .bool true &&
      output.get "keep" == .arr [.bool false,.bool false,.bool true,.bool true,.bool true] &&
      (← request "arb.dedupe" (.arr [])).get "keep" == .arr [] do
    throw (IO.userError "invalid duplicate selection")
  for bad in [Json.null,.num (-1),.num ⟨15,1⟩,.bool true,.str "2",.obj [],.arr []] do
    let .error err ← Runtime.Api.dispatch "arb.dedupe" (.arr [.num 3,bad])
      | throw (IO.userError "accepted invalid cardinality")
    unless err.code == "EAPIPROTOCOL" do throw (IO.userError "invalid cardinality diagnostic")

def arbAudit : IO Unit := do
  let start ← request "arb.audit" (.arr [.str "start",.bool true])
  unless start.text "code" == "EAUDITGLOBAL" &&
      start.text "message" == Arborist.AuditReport.globalFailure.message &&
      (← request "arb.audit" (.arr [.str "start",.bool false])) == .null &&
      (← request "arb.audit" (.arr [.str "load",.bool true])) == .arr [.str "actual",.str "ideal"] &&
      (← request "arb.audit" (.arr [.str "load",.bool false])) == .arr [.str "virtual"] &&
      (← request "arb.audit" (.arr [.str "filter",.bool true,.bool true])) ==
        .arr [.str "include",.str "exclude"] &&
      (← request "arb.audit" (.arr [.str "result",.bool true])) == .str "reify" do
    throw (IO.userError "unexpected audit plan")
  let .error err ← Runtime.Api.dispatch "arb.audit" (.arr [.str "start",.str "false"])
    | throw (IO.userError "accepted ambiguous global mode")
  unless err.code == "EAPIPROTOCOL" do throw (IO.userError "global mode diagnostic")

def arbSweepOwner : IO Unit := do
  let ask := fun location => request "arb.reifySweep" (.arr [.str "owner",.str location])
  for location in ["..","../","../other","../../pkg"] do
    unless (← ask location) == .null do throw (IO.userError "external file target")
  for (location,dir) in [("","node_modules"),("..internal","..internal/node_modules"),
      ("packages/demo","packages/demo/node_modules")] do
    unless (← ask location) == .str dir do throw (IO.userError "project directory owner")
  for invalid in ["/absolute","nested/../other",".GiT","./inside","double//path"] do
    let .error err ← Runtime.Api.dispatch "arb.reifySweep" (.arr [.str "owner",.str invalid])
      | throw (IO.userError "invalid directory owner")
    unless err.code == "EUNSAFEPATH" do throw (IO.userError "invalid owner diagnostic")

def arbIdealMissing : IO Unit := do
  let name := "demo"
  let raw := Json.obj [("name",.str name),("_id",.str "demo@1.0.0"),
    ("dist",.obj [("tarball",.str "https://registry.test/demo.tgz")])]
  let ask := fun verify pkg => request "arb.idealMissing"
    (.arr [.bool verify,.str name,.str "1",.null,pkg])
  let .arr [record,.arr edits] ← ask false raw
    | throw (IO.userError "incomplete registry dependency")
  unless record == .obj [("name",.str name)] && !edits.isEmpty do
    throw (IO.userError "incomplete dependency record and cache edits")
  for pkg in [raw.set "version" (.str "1.0.0"),raw.set "name" (.str "other")] do
    unless (← ask false pkg) == .null do throw (IO.userError "normal registry inspection")
  unless (← ask true raw) == .null do throw (IO.userError "verified manifest inspection")
  let .error err ← Runtime.Api.dispatch "arb.idealMissing"
    (.arr [.bool false,.str name,.str "file:./pkg",.null,raw])
    | throw (IO.userError "non-registry type accepted")
  unless err.code == "EAPIPROTOCOL" do throw (IO.userError "non-registry input")

def arbReifyGlobal : IO Unit := do
  let method := "arb.reifyGlobal"
  let top := "node_modules/@org/demo"
  let item := fun root path => Json.arr [.str "sparse", .str root, .str path]
  let direct ← request method (item top top)
  let child ← request method (item top (top ++ "/node_modules/util"))
  unless direct == .arr [.str "node_modules",.str "@org",.str "demo"] &&
      child == .arr [.str "node_modules",.str "@org",.str "demo",.str "node_modules",.str "util"] do
    throw (IO.userError "global package base and nested components")
  for bad in [item "other" top, item top (top ++ "-also"), item top (top ++ "/node_modules/.."),
      item top "node_modules/demo", item top (top ++ "/.git/node_modules/util")] do
    let .error e ← Runtime.Api.dispatch method bad
      | throw (IO.userError "unrelated global package accepted")
    unless e.code == "EUNSAFEPATH" do throw (IO.userError "global path diagnostics")
  let .error e ← Runtime.Api.dispatch method (.arr [.str "sparse", .str top])
    | throw (IO.userError "missing global path accepted")
  unless e.code == "EAPIPROTOCOL" do throw (IO.userError "global sparse request")

def arbGlobalBin : IO Unit := do
  let method := "arb.globalBin"
  let owner := "node_modules/@org/demo"
  let fields := fun op name => Json.arr [.str op,.str owner,.str name]
  for item in [fields "register" "bin/demo",fields "register" "share/man/man1/demo.1.gz",
      fields "target" (owner ++ "/bin/main")] do
    let reply ← request method item
    unless reply == .null do throw (IO.userError "global bin response")
  for item in [fields "register" "bin/demo/second",fields "register" "share/man/man1/demo.2",
      fields "target" (owner ++ "2/bin/main"),fields "target" (owner ++ "/../bin/main"),
      fields "target" (owner ++ "/.gIt/HEAD")] do
    let .error e ← Runtime.Api.dispatch method item
      | throw (IO.userError "invalid global bin accepted")
    unless e.code == "EUNSAFEPATH" do throw (IO.userError "global bin path error")
  let .error e ← Runtime.Api.dispatch method (.arr [.str "target",.str owner])
    | throw (IO.userError "missing global bin target accepted")
  unless e.code == "EAPIPROTOCOL" do throw (IO.userError "global bin request")

def arbIdealLocator : IO Unit := do
  let version := "1.1.1"
  let addr := "git+ssh://git@packages.test:a/b/c.git#branch"
  let pkg := Json.obj [("name",.str "demo"),("version",.str version),
    ("dist",.obj [("tarball",.str addr)]),("_resolved",.str "other")]
  let args := fun verify versions => Json.arr [
    .bool verify,.str "demo",.str "1",.null,pkg,.arr versions]
  let method := "arb.idealLocator"
  let .arr [.str located,.arr changes] ← request method (args false [.str version])
    | throw (IO.userError "missing ideal Git locator")
  unless located == addr && changes.contains (.arr [.str "set",.str "_resolved",.str addr]) do
    throw (IO.userError "ideal metadata must use the advertised locator")
  for (input,code) in [(args true [.str version],"ERR_INVALID_URL"),
      (args false [.str version,.str "1.1.2"],"EMANIFESTMISMATCH"),
      (args false [.bool true],"EAPIPROTOCOL")] do
    let .error e ← Runtime.Api.dispatch method input
      | throw (IO.userError "unexpected ideal metadata acceptance")
    unless e.code == code do throw (IO.userError "ideal locator diagnostics")
  let .error deny ← Runtime.Api.dispatch "arb.idealFetch" (.arr [
    .str "/",.str "/",.str "",.str "demo",.str addr,.obj [("git",.str "none")],.bool true])
    | throw (IO.userError "Git policy not applied to metadata locator")
  unless deny.code == "EALLOWGIT" do throw (IO.userError "Git source policy")

def arbIdealDamaged : IO Unit := do
  let version := "1.1.1"
  let method := "arb.idealDamaged"
  let args := fun value verify keys => Json.arr [.bool verify,.str "demo",.str "1",.null,
    .obj [("name",.str "demo"),("version",.str version),("dist",.obj [("tarball",value)]),
      ("_resolved",.str "unrelated")],.arr keys]
  for text in ["not a locator","unusable text 22"] do
    let .arr [.null,.arr edits] ← request method (args (.str text) false [.str version])
      | throw (IO.userError "unexpected download plan for invalid text")
    unless edits.contains (.arr [.str "set",.str "_resolved",.str text]) do
      throw (IO.userError "explicit damaged resolution must survive in the tree")
    for (row,code) in [(args (.str text) true [.str version],"ERR_INVALID_URL"),
        (args (.str text) false [.str "1.1.2"],"EMANIFESTMISMATCH"),
        (args (.str text) false [.null],"EAPIPROTOCOL")] do
      let .error e ← Runtime.Api.dispatch method row
        | throw (IO.userError "accepted damaged metadata despite incompatible fields")
      unless e.code == code do throw (IO.userError "unexpected damaged locator error")
  for value in ["file:my archive.tgz","a path/to/file","1.1.1 - 1.1.2","a path.tgz"] do
    let .error e ← Runtime.Api.dispatch method (args (.str value) false [.str version])
      | throw (IO.userError "accepted locator as inert text")
    unless e.code == "ERR_INVALID_URL" do throw (IO.userError "invalid archive diagnostics")

def run : IO Unit := do
  arbIdealDamaged
  arbIdealLocator
  arbGlobalBin
  arbReifyGlobal
  arbIdealMissing
  arbSweepOwner
  arbAudit
  arbDedupe
  arbReportCalculator
  arbReportCache
  arbReportRange
  arbReportGraph
  arbReportChoice
  arbReportItem
  arbReportRequest
  arbReifyEntry
  arbReportInventory
  arbReifyPackages
  arbReifySweep
  arbReifyTrash
  arbReifyBuild
  arbReifyRestore
  arbReifyBundles
  arbReifyUnpack
  arbReifyNode
  arbReifyExtract
  arbReifyContents
  arbReifyPatch
  arbReifyLink
  arbReifySparse
  arbReifyPath
  arbReifyRetire
  arbReifySave
  arbReifyFinish
  arbReifyLinked
  arbReifyTrees
  arbIsolatedTree
  arbIsolatedKey
  arbIsolatedGraph
  arbRebuildScript
  arbReifyFailure
  arbBinLinks
  arbBinFile
  arbBinCheck
  arbRebuildQueue
  arbRebuildSet
  arbRebuildScope
  arbIdealEntry
  arbIdealExtract
  arbIdealFetch
  arbIdealBuild
  arbIdealLinks
  arbIdealPlacement
  arbIdealPeers
  arbIdealEdge
  arbIdealCandidate
  arbIdealManifest
  arbIdealInflate
  arbIdealTasks
  arbIdealRequests
  arbIdealReport
  arbIdealAdd
  arbIdealUpdates
  arbIdealProblems
  arbIdealFlags
  arbIdealInit
  arbIdealQueue
  arbIdealExtensions
  arbIdealFinish
  arbIdealChecks
  arbIdealSettings
  arbInstallChecks
  arbActual
  arbActualPaths
  arbVirtual
  arbVirtualEdges
  arbWorkspaceDisk
  arbManifest
  arbWorkspaceMap
  arbWorkspaceSet
  arbConstructor
  arbReview
  arbScriptPolicy
  arbScriptIdentity
  arbInstallScripts
  arbPackumentCache
  arbSignals
  arbPlace
  arbPlacePrune
  arbPlaceConflict
  arbPlacement
  arbDiffTree
  arbDiffScope
  arbDiffAction
  arbIsolated
  arbRealpath
  arbTracker
  arbQueryNotices
  arbQueryUpdates
  arbQueryMatch
  arbQueryPlan
  arbLink
  arbNodeRoot
  arbNodeMove
  arbNodeData
  arbNodeRelations
  arbNodeDeps
  arbNodeOverrides
  arbNodeBins
  configPure
  arbNodeExplain
  arbNodeBundle
  arbNodeInfo
  arbNodeFlags
  arbDependencies
  arbLockSave
  arbLockCommit
  arbLegacyWrite
  arbLockFormat
  arbLockEdge
  arbLockLoad
  arbHiddenLock
  arbLockDocument
  arbLegacyLock
  arbLockMeta
  arbYarn
  arbTreeCheck
  arbPrintable
  arbEdge
  arbOverrides
  arbFlags
  arbPeerSets
  arbOptional
  arbGather
  arbNesting
  arbPatchFile
  arbPatches
  arbRegistry
  arbIdentity
  arbValidity
  arbAge
  arbResolution
  arbLockSpec
  arbSpec
  execPure
  arbPure
  arbInventory
  arbDebug
  arbCaseMap
  arbPaths
  arbChanges
  arbTransform
  arbLoader
  arbDiscovery
  arbHash
  arbApply
  arbMatch
  arbSelectors
  arbCanonical
  configAuthError
  configAgent
  configSelection
  configProjection
  configCatalog
  configHelp
  configDefinition
  configSave
  configAuth
  configCredential
  configExport
  configRoot
  configLoad
  configNotice
  configStore
  configFields
  configType
  configText
  broker
  values
  graphs
  actual
  membership
  transport
  http
  streams
  access
  search
  version
  documents
  hooks
  binary
  packing
  storage
  packOrder
  packDigest
  packFetch
  packRemote
  packReceipt
  packument
  packPick
  claims
  registryPack
  packTrust
  packAttest
  packGit
  packGitStore
  packGitRetry
  packGitNetwork
  gitFallback
  prepareGit
  packInput
  diffFormat
  diffUntar
  installedDiff
  diffSource
  diffPair
  diffBuffers
  withdrawal
  submission
  publicationProof
  publishBuild
  execLookup
  execPolicy
  execRun
  execLock
  execMatch
  execSearch
  execCache

end Tests.Api
