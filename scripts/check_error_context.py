"""UTF-16 offsets and clipped syntax diagnostics from the bundled JS parser."""

from check_data import check_values


ORACLE = """
const enhanced = require('json-parse-even-better-errors')
const text = x => Buffer.from(x, 'utf8').toString('utf8')
console.log(JSON.stringify(inputs.map(s => {
  try { enhanced(s) } catch (e) {
    if (e.code !== 'EJSONPARSE' || !(e.systemError instanceof SyntaxError)) throw e
    return [e.position, text(e.systemError.message), text(e.message)]
  }
  throw Error('Expected invalid JSON input')
})))
"""


def cases():
    for bad in ("🌯", "𐀀", "\U0010ffff", "⚙", "@", "!", "☃", "\x01", "é"):
        for start in (0, 1, 8, 9, 10, 11, 12, 18, 19, 20, 21, 39, 40):
            for ending in ("", "!", "🚉"*10, "📖a"*14, "x"*41, "e\u0301"*6, "x"*8, "x"*9, "x"*10, "x"*11):
                yield " " * start + bad + ending
    for value in ("🚄", "a🚉", "🍃\r\n", "界", "é", "𐀀🦋", "🌈 a"):
        for n in range(32):
            # Place the malformed token on both sides of a surrogate pair at
            # the 10/20 unit window limits. Newlines belong between values.
            pad = value.replace("\r\n", "") * n
            for sep in (" ", "\r\n"):
                yield '{"' + pad + '":1,' + sep + "}"
                yield '{"a":"' + pad + '",' + sep + '"k":@' + pad
                yield '["' + pad + '",' + sep
                yield '["' + pad + '"' + sep + '"more"]'
    for body in ('{"🐣":}', '{"🐣" }', "[", "{", "", "hello", '{"a":', "🚇", "🚟" * 26):
        yield body
        yield "\ufeff" + body


def check_error_context(npm, env, binary):
    check_values(npm, env, binary, "jsonErrorContext", list(cases()), ORACLE, deny_tcp=True)
