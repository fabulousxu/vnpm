import Vnpm.Package.Query

namespace Tests.Query

open Vnpm Vnpm.Package.Query

-- test/lib/utils/queryable.js "query", "missing key", "get values"
def singleQuery : IO Unit := do
  let obj := Json.obj [("foo", .obj [("bar", .str "bar")])]
  let .ok (some all) := readOne obj "" | throw (IO.userError "empty query")
  unless asJson all == .obj [("", obj)] do throw (IO.userError "empty query lost object")
  for key in ["missing", "foo.missing", "missing[bar]"] do
    let .ok none := readOne obj key | throw (IO.userError "missing key must return undefined")
  let .ok (some fields) := readOne obj "foo.bar" | throw (IO.userError "nested query")
  unless (fields.lookup "foo.bar").join == some (.str "bar") do
    throw (IO.userError "nested get")
  let named := Json.obj [("", .str "literal")]
  let .ok many := read named [""] | throw (IO.userError "array with empty path")
  unless many == [("", some (.str "literal"))] do throw (IO.userError "literal empty key")
  let .ok (some whole) := readOne named "" | throw (IO.userError "explicit empty query")
  unless whole == [("", some named)] do throw (IO.userError "empty key shadowed document")
  let array := Json.arr [.str "item"]
  let .ok (some result) := readOne array "" | throw (IO.userError "empty query of array")
  unless result == [("", some array)] do throw (IO.userError "empty query unwrapped array")

def nestedQueries : IO Unit := do
  let .ok data := Json.parse r#"{
    "o":"o","single":["item"],"w":["a","b","c"],
    "list":[{"name":"first"},{"name":"second"}],"foo":{"bar":"bar","baz":"baz"},
    "lorem":{"ipsum":"ipsum","dolor":["a","b","c",{"sit":["amet"]}]},
    "a":[[[{"b":[[{"c":"d"}]]}]]]
  }"# | throw (IO.userError "nested query fixture")
  let .ok multi := read data ["foo.baz", "lorem.dolor[0]"] true |
    throw (IO.userError "multiple queries")
  unless multi == [("foo.baz", some (.str "baz")), ("lorem.dolor[0]", some (.str "a"))] do
    throw (IO.userError "multiple path results")
  for (key, expected) in [
      ("lorem.dolor[3].sit[0]", r#"{"lorem.dolor[3].sit[0]":"amet"}"#),
      ("a[0][0][0].b[0][0].c", r#"{"a[0][0][0].b[0][0].c":"d"}"#),
      ("o", r#"{"o":"o"}"#), ("w", r#"{"w":["a","b","c"]}"#),
      ("single", r#"{"single":"item"}"#),
      ("list.name", r#"{"list[0].name":"first","list[1].name":"second"}"#)] do
    let .ok (some fields) := readOne data key | throw (IO.userError s!"query failed for {key}")
    unless (asJson fields).render == expected do throw (IO.userError s!"wrong result for {key}")
    let .ok group := read data [key] true | throw (IO.userError s!"array of queries for {key}")
    unless group == fields do throw (IO.userError s!"mismatched projection for {key}")
  for key in ["lorem.dolor[]", "lorem.dolor[].sit[0]"] do
    let .error err := readOne data key | throw (IO.userError s!"invalid query accepted for {key}")
    unless err.code == "EINVALIDSYNTAX" do throw (IO.userError s!"wrong query error for {key}")

-- Queryable mutates a document between calls. Use the previous Lean result,
-- including the state before a rejected update, for the next step.
private inductive Edit where
  | set (key value expected : String)
  | force (key value expected : String)
  | put (key : String) (value : Json) (expected : String)
  | erase (key expected : String)
  | reject (key : String) (value : Json) (code : String)

private def sequence (initial : String) (steps : List Edit) : IO Unit := do
  let .ok start := Json.parse initial | throw (IO.userError "bad query input")
  let mut data := start
  let mut draft := Draft.packed start
  for step in steps do
    let (key, value, force, expected) := match step with
      | .set k v out => (k, some (.str v), false, out)
      | .force k v out => (k, some (.str v), true, out)
      | .put k v out => (k, some v, false, out)
      | .erase k out => (k, none, false, out)
      | .reject k v code => (k, some v, false, code)
    -- Keep the single-edit checks and also carry the unmaterialized package
    -- through the entire sequence, as pkg does before PackageJson.update.
    let actual := write data key value force
    let pending := draft.edit key value force
    if let .reject .. := step then
      let .error err := actual | throw (IO.userError s!"accepted invalid edit {key}")
      unless err.code == expected do throw (IO.userError s!"{key}: unexpected {err.code}")
      let .error other := pending | throw (IO.userError s!"draft accepted invalid edit {key}")
      unless other == err do throw (IO.userError s!"{key}: draft changed error")
    else
      let .ok next := actual | throw (IO.userError s!"edit failed for {key}")
      unless next.render == expected do throw (IO.userError s!"{key}: got {next.render}")
      data := next
      let .ok edited := pending | throw (IO.userError s!"draft edit failed for {key}")
      unless edited.json.render == expected do throw (IO.userError s!"{key}: draft mismatch")
      draft := edited

-- test/lib/utils/queryable.js "set property values"
def objectEdits : IO Unit := do
  sequence r#"{"foo":{"bar":"bar"}}"# [
    .set "foo.baz" "baz" r#"{"foo":{"bar":"bar","baz":"baz"}}"#,
    .set "foo[lorem.ipsum]" "LOREM IPSUM" r#"{"foo":{"bar":"bar","baz":"baz","lorem.ipsum":"LOREM IPSUM"}}"#,
    .set "a.b[c.d]" "omg" r#"{"foo":{"bar":"bar","baz":"baz","lorem.ipsum":"LOREM IPSUM"},"a":{"b":{"c.d":"omg"}}}"#,
    .set "a.b[e][f.g][1.0.0]" "multiple"
      r#"{"foo":{"bar":"bar","baz":"baz","lorem.ipsum":"LOREM IPSUM"},"a":{"b":{"c.d":"omg","e":{"f.g":{"1.0.0":"multiple"}}}}}"#,
    .set "a.b[e][f.g][2.0.0].author.name" "Ruy Adorno"
      r#"{"foo":{"bar":"bar","baz":"baz","lorem.ipsum":"LOREM IPSUM"},"a":{"b":{"c.d":"omg","e":{"f.g":{"1.0.0":"multiple","2.0.0":{"author":{"name":"Ruy Adorno"}}}}}}}"#,
    .set "a.b[e][f.g][2.0.0].author[url]" "https://npmjs.com"
      r#"{"foo":{"bar":"bar","baz":"baz","lorem.ipsum":"LOREM IPSUM"},"a":{"b":{"c.d":"omg","e":{"f.g":{"1.0.0":"multiple","2.0.0":{"author":{"name":"Ruy Adorno","url":"https://npmjs.com"}}}}}}}"#,
    .set "a.b[e][f.g][2.0.0].author[foo][bar].lorem.ipsum[dolor][sit][amet].omg" "O_O"
      r#"{"foo":{"bar":"bar","baz":"baz","lorem.ipsum":"LOREM IPSUM"},"a":{"b":{"c.d":"omg","e":{"f.g":{"1.0.0":"multiple","2.0.0":{"author":{"name":"Ruy Adorno","url":"https://npmjs.com","foo":{"bar":{"lorem":{"ipsum":{"dolor":{"sit":{"amet":{"omg":"O_O"}}}}}}}}}}}}}}"#,
    .reject "foo.bar.nest" (.str "should throw") "EOVERRIDEVALUE",
    .force "foo.bar.nest" "use the force!"
      r#"{"foo":{"bar":{"nest":"use the force!"},"baz":"baz","lorem.ipsum":"LOREM IPSUM"},"a":{"b":{"c.d":"omg","e":{"f.g":{"1.0.0":"multiple","2.0.0":{"author":{"name":"Ruy Adorno","url":"https://npmjs.com","foo":{"bar":{"lorem":{"ipsum":{"dolor":{"sit":{"amet":{"omg":"O_O"}}}}}}}}}}}}}}"#]
  sequence "{}" [
    .set "foo.bar.baz" "BAZ" r#"{"foo":{"bar":{"baz":"BAZ"}}}"#,
    .set "foo.bar.bario" "bario" r#"{"foo":{"bar":{"baz":"BAZ","bario":"bario"}}}"#,
    .set "lorem" "lorem" r#"{"foo":{"bar":{"baz":"BAZ","bario":"bario"}},"lorem":"lorem"}"#,
    .set "foo.bar[foo.bar]" "foo.bar.with.dots"
      r#"{"foo":{"bar":{"baz":"BAZ","bario":"bario","foo.bar":"foo.bar.with.dots"}},"lorem":"lorem"}"#]

-- test/lib/utils/queryable.js "set arrays". JSON serializes holes as null.
def arrayEdits : IO Unit := do
  sequence "{}" [
    .set "foo[1]" "b" r#"{"foo":[null,"b"]}"#,
    .set "foo[0]" "a" r#"{"foo":["a","b"]}"#,
    .set "foo[2]" "c" r#"{"foo":["a","b","c"]}"#,
    .set "foo[2]" "C" r#"{"foo":["a","b","C"]}"#,
    .reject "foo[2].bar" (.str "bar") "EOVERRIDEVALUE",
    .force "foo[2].bar" "bar" r#"{"foo":["a","b",{"bar":"bar"}]}"#,
    .set "foo[3].foo" "surprise surprise, another foo"
      r#"{"foo":["a","b",{"bar":"bar"},{"foo":"surprise surprise, another foo"}]}"#,
    .set "foo[3].foo" "FOO" r#"{"foo":["a","b",{"bar":"bar"},{"foo":"FOO"}]}"#]
  sequence "{}" [
    .set "foo[0].bar[1].baz.bario[0][0][0]" "something"
      r#"{"foo":[{"bar":[null,{"baz":{"bario":[[["something"]]]}}]}]}"#,
    .set "foo[0].bar[1].baz.bario[0][1][0]" "something else"
      r#"{"foo":[{"bar":[null,{"baz":{"bario":[[["something"],["something else"]]]}}]}]}"#,
    .put "foo" .null r#"{"foo":null}"#,
    .set "foo.bar" "bar" r#"{"foo":{"bar":"bar"}}"#]
  sequence r#"{"arr":["a","b"]}"# [
    .set "arr[]" "c" r#"{"arr":["a","b","c"]}"#,
    .set "arr[].foo" "foo" r#"{"arr":["a","b","c",{"foo":"foo"}]}"#,
    .set "arr[].bar.name" "BAR" r#"{"arr":["a","b","c",{"foo":"foo"},{"bar":{"name":"BAR"}}]}"#,
    .set "foo.bar.baz[].lorem.ipsum" "something"
      r#"{"arr":["a","b","c",{"foo":"foo"},{"bar":{"name":"BAR"}}],"foo":{"bar":{"baz":[{"lorem":{"ipsum":"something"}}]}}}"#,
    .set "foo.bar.baz[].lorem.array[]" "new item"
      r#"{"arr":["a","b","c",{"foo":"foo"},{"bar":{"name":"BAR"}}],"foo":{"bar":{"baz":[{"lorem":{"ipsum":"something"}},{"lorem":{"array":["new item"]}}]}}}"#]
  sequence r#"{"arr":["a","b"]}"# [
    .reject "arr.foo" (.str "foo") "ENOADDPROP",
    .force "arr.foo" "foo" r#"{"arr":{"0":"a","1":"b","foo":"foo"}}"#,
    .force "bar[]" "item" r#"{"arr":{"0":"a","1":"b","foo":"foo"},"bar":["item"]}"#,
    .force "bar[]" "something else" r#"{"arr":{"0":"a","1":"b","foo":"foo"},"bar":["item","something else"]}"#]
  sequence r#"{"arr":[null]}"# [
    .set "arr[]" "b" r#"{"arr":[null,"b"]}"#,
    .set "arr[0]" "a" r#"{"arr":["a","b"]}"#,
    .put "lorem.ipsum" (.num 3) r#"{"arr":["a","b"],"lorem":{"ipsum":3}}"#,
    .reject "lorem[]" (.num 4) "ENOAPPEND",
    .put "lorem[0]" (.num 3) r#"{"arr":["a","b"],"lorem":{"0":3,"ipsum":3}}"#,
    .put "lorem.1" (.num 3) r#"{"arr":["a","b"],"lorem":{"0":3,"1":3,"ipsum":3}}"#]

-- test/lib/utils/queryable.js "set arrays". Check property presence
-- independently of JSON, where holes and literal nulls look the same.
def sparseEdits : IO Unit := do
  let root := Draft.packed (.obj [])
  let .ok initial := root.edit "foo[1]" (some (.str "b")) |
    throw (IO.userError "sparse assignment")
  let some (.arr [none, some (.packed (.str "b"))]) := initial.get? "foo" |
    throw (IO.userError "index zero should be absent")
  let .ok filled := initial.edit "foo[0]" (some .null) |
    throw (IO.userError "fill a hole with null")
  let some (.arr [some (.packed .null), some (.packed (.str "b"))]) := filled.get? "foo" |
    throw (IO.userError "explicit null should be present")
  unless initial.json == filled.json do throw (IO.userError "serialize an array hole")
  for (draft, expected) in [(initial, r#"{"foo":{"1":"b","k":"c"}}"#),
      (filled, r#"{"foo":{"0":null,"1":"b","k":"c"}}"#)] do
    let .ok spread := draft.edit "foo.k" (some (.str "c")) true |
      throw (IO.userError "object spread")
    unless spread.json.render == expected do throw (IO.userError "lost slot presence")
  let .ok nested := root.edit "foo[0].bar[1].baz.bario[0][0][0]" (some (.str "something")) |
    throw (IO.userError "deep sparse assignment")
  let some (.arr [some child]) := nested.get? "foo" | throw (IO.userError "outer array")
  let some (.arr [none, some _]) := child.get? "bar" | throw (IO.userError "nested hole")
  let .ok shifted := initial.edit "foo[0]" none | throw (IO.userError "splice a hole")
  unless shifted.json.render == r#"{"foo":["b"]}"# do throw (IO.userError "splice indexing")
  let .error limit := root.edit "foo[2147483647]" (some .null) |
    throw (IO.userError "unbounded draft allocation")
  unless limit.code == "ERANGE" do throw (IO.userError "wrong draft allocation error")

-- test/lib/utils/queryable.js "delete values"
def deletions : IO Unit := do
  sequence r#"{"foo":{"bar":{"lorem":"lorem"}}}"# [
    .erase "foo.bar.lorem" r#"{"foo":{"bar":{}}}"#,
    .erase "foo" "{}",
    .set "foo.a.b.c[0]" "value" r#"{"foo":{"a":{"b":{"c":["value"]}}}}"#,
    .erase "foo.a.b.c[0]" r#"{"foo":{"a":{"b":{"c":[]}}}}"#,
    .set "foo.a.b.c[1][0].foo.bar[0][0]" "value"
      r#"{"foo":{"a":{"b":{"c":[null,[{"foo":{"bar":[["value"]]}}]]}}}}"#,
    .erase "foo.a.b.c[1]" r#"{"foo":{"a":{"b":{"c":[null]}}}}"#]

def run : IO Unit := do
  singleQuery
  nestedQueries
  objectEdits
  arrayEdits
  sparseEdits
  deletions
  -- test/lib/utils/queryable.js "bracket lovers", "set arrays", "forbidden keys".
  let .ok data := Json.parse "{\"scripts\":{\"a.b\":\"test\"},\"list\":[{\"name\":\"a\"}]}" |
    throw (IO.userError "fixture")
  let .ok fields := read data ["scripts[a.b]", "list.name", "missing"] |
    throw (IO.userError "query")
  unless fields == [("scripts[a.b]", some (.str "test")), ("list[0].name", some (.str "a"))] do
    throw (IO.userError "brackets and array projection")
  let .ok extended := write data "list[].name" (some (.str "b")) |
    throw (IO.userError "append failed")
  let .ok result := write extended "list[0]" none | throw (IO.userError "delete failed")
  unless result.get "list" == Json.arr [.obj [("name", .str "b")]] do
    throw (IO.userError "array splice")
  for key in ["__proto__", "scripts.constructor", "list[0][prototype]"] do
    for value in [some (Json.str "blocked"), none] do
      let .error err := write data key value true | throw (IO.userError "forbidden key")
      unless err.code == "EFORBIDDENKEY" do throw (IO.userError "wrong key error")
  let .error invalid := read data ["list[]"] | throw (IO.userError "read append")
  unless invalid == emptyBracket do throw (IO.userError "syntax error")
  let .error limit := assignArray [] "2147483647" (some .null) |
    throw (IO.userError "unbounded sparse allocation")
  unless limit.code == "ERANGE" do throw (IO.userError "missing resource limit")
  IO.println "Package query, array edit and forbidden key tests passed."

end Tests.Query
