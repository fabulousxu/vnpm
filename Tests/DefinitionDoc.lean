import Vnpm.Documentation.Definition

namespace Tests.DefinitionDoc

open Vnpm Vnpm.Documentation

private def check (d : Definition) (expected : String) (columns : Option Nat := none) : IO Unit := do
  let actual := d.describe columns
  unless actual == expected do
    throw (IO.userError s!"description {d.ref} at {columns}: expected {repr expected}, got {repr actual}")
  let frame := Json.arr [.str (toString (columns.getD 80)), .str d.key, .str d.defaultDescription,
    .str d.typeDescription, .str d.description,
    if d.deprecated.isEmpty then .null else .str d.deprecated,
    if d.exclusive.isEmpty then .null else .str (String.intercalate "`, `" d.exclusive),
    .bool d.envExport]
  let .ok (.str response) := Api.ConfigHelp.plan frame |
    throw (IO.userError s!"config API rejected {d.ref}")
  unless response == expected do throw (IO.userError s!"config API mismatch for {d.ref}")

-- workspaces/config/test/definitions/definition.js, 'basic definition'.
-- The final blank lines depend on which optional fields are present.
private def basic : IO Unit := do
  check ⟨"key","key","just a test thingie","\"some default value\"","Number or String","",[],true,false⟩
    "#### `key`\n\n* Default: \"some default value\"\n* Type: Number or String\n\njust a test thingie\n\n"
  check ⟨"deprecated","deprecated","  it should not be used\n  ever\n\n  not even once.\n\n",
      "A number bigger than 1","An expression of a numeric quantity using numerals",
      "do not use this",[],true,false⟩
    ("#### `deprecated`\n\n* Default: A number bigger than 1\n" ++
      "* Type: An expression of a numeric quantity using numerals\n* DEPRECATED: do not use this\n\n" ++
      "it should not be used ever\n\nnot even once.\n\n")
  check ⟨"exclusive","exclusive","a number","1234","Number","",["x"],true,false⟩
    ("#### `exclusive`\n\n* Default: 1234\n* Type: Number\n\na number\n\n" ++
      "This config cannot be used with: `x`")
  check ⟨"methane","methane",
      "\n      This is bad for the environment, for our children, do not put it there.\n    ",
      "\"CH4\"","Greenhouse Gas","",[],false,false⟩
    ("#### `methane`\n\n* Default: \"CH4\"\n* Type: Greenhouse Gas\n\n" ++
      "This is bad for the environment, for our children, do not put it there.\n\n" ++
      "This value is not exported to the environment for child processes.")

-- test/lib/docs.js, 'config' / 'all definitions'.
private def table : IO Unit := do
  check ⟨"save-dev","save-dev",
      "\n      Save installed packages to a package.json file as `devDependencies`.\n    ",
      "false","Boolean","",["save-optional","save-peer","save-prod"],true,true⟩
    ("#### `save-dev`\n\n* Default: false\n* Type: Boolean\n\n" ++
      "Save installed packages to a package.json file as `devDependencies`.\n\n" ++
      "This config cannot be used with: `save-optional`, `save-peer`, `save-prod`")

-- workspaces/config/test/definitions/definition.js, 'long description'.
private def wrapping : IO Unit := do
  let d : Definition := ⟨"ref","n","😀😀😀😀😀😀😀 x y\t😀    alpha\n\n* first item wraps here\n* second item",
    "true","Boolean","",[],true,false⟩
  let head := "#### `n`\n\n* Default: true\n* Type: Boolean\n\n"
  for n in [0,19,20] do
    check d (head ++ "😀😀😀😀😀😀😀 x\ny\t😀 alpha\n\n* first item wraps\n  here\n* second item\n\n") (some n)
  for n in [none,some 40,some 80,some 9000] do
    check d (head ++ "😀😀😀😀😀😀😀 x y\t😀 alpha\n\n* first item wraps here\n* second item\n\n") n
  let code : Definition := ⟨"code","code",
    "\n     before   x\n\n     ```js\n     a();\n\n       b  c\n     ```\n\n     after     words\n",
    "\"\"","String","",[],true,false⟩
  check code ("#### `code`\n\n* Default: \"\"\n* Type: String\n\n" ++
    "before x\n\n```js\na();\n\n  b  c\n```\n\nafter words\n\n") (some 20)
  -- A block containing only three backticks also ends with three backticks.
  check {code with description := "\n     ```\n\n      long     words\n\n     ```\n\n     after     words\n"}
    ("#### `code`\n\n* Default: \"\"\n* Type: String\n\n" ++
      "```\n\nlong words\n\n```\n\nafter words\n\n")
  check ⟨"combo","combo","\uFEFF hello \n   there\n\n  line   2\u00A0","\"\"","String",
      "\n  use    newer\n  value\n",["x","y","z"],false,false⟩
    ("#### `combo`\n\n* Default: \"\"\n* Type: String\n* DEPRECATED: use\n  newer value\n\n" ++
      "hello there\n\nline 2\n\nThis config\ncannot be used\nwith: `x`, `y`,\n`z`\n\n" ++
      "This value is\nnot exported to\nthe environment\nfor child\nprocesses.") (some 20)

  check ⟨"long","long","  first\n\n    second\n      third\n\n\n\n  fourth   ",
      "    a b c d e f g h i j k l m n o\n    p q r s t u v w x y z",
      "\t\tNo\tspaces\u00A0here\t","",[],true,false⟩
    ("#### `long`\n\n* Default: a b c d e f g h i j k l m n\n  o p q r s t u v w x y z\n" ++
      "* Type: No\tspaces\u00A0here\n\nfirst\n\nsecond third\n\n\n\nfourth\n\n") (some 40)

def run : IO Unit := do
  basic
  table
  wrapping
  IO.println "Configuration definition Markdown and workspace rendering passed."

end Tests.DefinitionDoc
