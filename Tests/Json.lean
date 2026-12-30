import Lean.Data.Json
import Vnpm.Data.Json
import Vnpm.Data.ManifestJson
import Vnpm.Data.JsonError

namespace Tests.Json

open Vnpm

private def scalarTests : IO Unit := do
  -- Compare the pre-P11 parser's exact decimal and Unicode behavior, including
  -- invalid tokens and unpaired UTF-16 which Lean strings cannot represent.
  for a in ["", "-", "+", "0", "-0", "-12", "7", "01", "1.", "3.00", "300.0001"] do
    for b in ["", ".", ".0", ".1", "E", "e+", "e0", "E-01", "E+20", "e0001", "e-123", "e100001"] do
      let token := a ++ b
      match Lean.Json.parse token, Json.parse token with
      | .ok (.num n), .ok (.num v) =>
        unless v.mantissa == n.mantissa && v.exponent == n.exponent do
          throw <| IO.userError s!"decimal differs: {token}"
      | .error _, .error _ => pure ()
      | _, _ => throw <| IO.userError s!"decimal validity differs: {token}"
  -- lib/commands/pkg.js clones the queried data through JSON.stringify.
  -- Lockfile decoding and application protocol values keep the exact parser.
  for (token, expected) in [("9007199254740993", "9007199254740992"),
      ("-9007199254740995", "-9007199254740996"), ("1.8e308", "null"), ("-9e999999", "null"),
      ("1.29999999999999999", "1.3"), ("4.941e-324", "5e-324"), ("-1e-4000", "0")] do
    let .ok parsed := ManifestJson.parseFile ("\uFEFF[" ++ token ++ "]") |
      throw (IO.userError ("package number rejected: " ++ token))
    unless parsed.render == "[" ++ expected ++ "]" do
      throw (IO.userError ("incorrect package number: " ++ token))
  let .ok (.num big) := Json.parseFile "9007199254740993" | throw (IO.userError "exact JSON")
  unless big.mantissa == 9007199254740993 && big.exponent == 0 do
    throw (IO.userError "exact JSON rounded through binary64")
  for token in ["1e+", "0.", "1e-9x", "++1", "01e2", ".5", "-00", "2e999999!"] do
    if (ManifestJson.parse token).toOption.isSome then
      throw (IO.userError ("invalid package number accepted: " ++ token))
  let escapes := ["\\uD800","\\udbff","\\uDc00","\\udFFF","\\uDEAD","\\u0000","\\uFFFF",
    "\\u000","\\u000g","\\uZZZZ","\\t","\\'","\\n","\\a","\\\\","\\/","x","\n",""]
  for a in escapes do
    for b in escapes do
      let token := "\"" ++ a ++ b ++ "\""
      match Lean.Json.parse token, Json.parse token with
      | .ok (.str l), .ok (.str r) =>
        unless l == r do throw <| IO.userError s!"string differs: {token}"
      | .error _, .error _ => pure ()
      | _, _ => throw <| IO.userError s!"string validity differs: {token}"
  let small : Decimal := ⟨1,10^20⟩
  unless (small < 1) && (0 < small) && (small < (⟨3,3⟩ : Decimal)) &&
      (small > (⟨1,10^20+1⟩ : Decimal)) && toString small == "1e-100000000000000000000" &&
      Decimal.divide (-123) small.exponent == -1 && Decimal.divide 123 small.exponent == 0 &&
      Decimal.divide (-123) 2 == -2 && Decimal.divide 123 2 == 1 do
    throw (IO.userError "decimal scale and bounded arithmetic")
  for (a,b) in [("1.0", "1"), ("12.00", "12"), ("1.01", "1.01"),
      ("10.01e-8", "1.001e-7"), ("000", "invalid"), ("1e-6", "0.000001"),
      ("-0.0", "0"), ("1e+21", "1e+21"), ("1e20", "100000000000000000000")] do
    let result := ((Json.parse a).toOption.map (fun v => v.render)).getD "invalid"
    unless result == b do throw <| IO.userError s!"decimal render: {a}, got {result}"

private def memberTests : IO Unit := do
  -- JSON.parse and Object.keys affect manifest, lockfile and config order.
  let indexed := ["0","2","11","4294967294"]
  let ordinary := ["4294967295","01","-0","00","10000000000","","key","Key",
    "é","e\u0301","🍐","2 "]
  let keys := ordinary ++ indexed
  for a in keys do
    for b in keys do
      for c in keys do
        let fields : Json.Fields := [(a,.bool false),(b,.arr [.str "value"]),(c,.null)]
        let out := Json.object fields
        let names := [a,b,c]
        let order := indexed.filter names.contains ++
          (names.filter ordinary.contains).eraseDups
        unless out.fields.map Prod.fst == order do
          throw (IO.userError s!"JSON order {repr names}")
        for key in ["missing",a,b,c] do
          unless out.get? key == fields.reverse.lookup key do
            throw (IO.userError s!"JSON lookup {repr names} {repr key}")
  let entries := (List.range 4096).flatMap fun i =>
    [(s!"k{i}",Json.bool false),(toString (4095-i),.null),(s!"k{i}",.bool true)]
  let big := Json.object entries
  unless big.fields.length == 8192 && big.fields.head? == some ("0",.null) &&
      big.fields.getLast? == some ("k4095",.bool true) &&
      big.get? "k1024" == some (.bool true) && big.get? "k4096" == none do
    throw (IO.userError "large JSON key order and replacement")

def run : IO Unit := do
  scalarTests
  memberTests
  let message := JsonError.describe "🐣"
  unless message == "Unexpected token \"\\ud83d\" (0xD83D), \"🐣\" is not valid JSON while parsing '🐣'" &&
      (JsonError.original "🐣").2 == "Unexpected token '�', \"🐣\" is not valid JSON" &&
      -- The token is at UTF-16 offset 6. V8 only reports that offset in
      -- the missing-colon diagnostic. The unexpected-token form omits it.
      Utf16.length "{\"🐣\":" == 6 &&
      (JsonError.original "{\"🐣\":}") == (0, "Unexpected token '}', \"{\"🐣\":}\" is not valid JSON") &&
      (JsonError.original "{\"🐣\" }").1 == 6 &&
      JsonContext.render true [0xd83d, 0xdc23, 0xdabc] == "🐣\\udabc" &&
      JsonContext.render false [0xdddc, 65] == "�A" &&
      JsonContext.window [1,2,3,4] 1 1 == [1,2] do
    throw (IO.userError ("JSON context: " ++ message))
  -- package.json iteration order matters for did-you-mean, pkg get and run.
  let source := "{\"z\":true,\"11\":1,\"3\":2,\"01\":[],\"a\":null,\"z\":\"last\"}"
  let .ok value := Json.parse source | throw <| IO.userError "valid object rejected"
  unless value.render == "{\"3\":2,\"11\":1,\"z\":\"last\",\"01\":[],\"a\":null}" do
    throw <| IO.userError s!"enumeration: {value.render}"
  unless (Json.put "z" (.str "new") value.fields).map Prod.fst ==
      ["3", "11", "z", "01", "a"] do throw <| IO.userError "updated key moved"
  for text in [source, "{\"a\":[true,null,\"a\\nb\",{\"b\":-13.51}]}",
      "[\"\\uD83D\\uDE00\", \"测试\", \"\\t\"]", "{}", "[]", "null"] do
    let .ok j := Json.parseFile ("\uFEFF" ++ text) | throw <| IO.userError "file BOM"
    for indent in ["", "  ", "\t"] do
      let .ok parsed := Json.parse (j.render indent) | throw <| IO.userError "round-trip parse"
      unless parsed == j do throw <| IO.userError "JSON round trip changed values"
  for input in ["", "{}{}", "1.0e", "[1,]", "{\"a\"}", "[", "null true", "truex"] do
    unless (Json.parse input).toOption.isNone do throw <| IO.userError s!"accepted {input}"
  unless (Json.parse "[[]]" 1).toOption.isNone do throw <| IO.userError "depth limit"
  IO.println "Ordered JSON tests passed."

end Tests.Json
