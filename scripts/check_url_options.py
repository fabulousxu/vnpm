"""Input cases for nopt/lib/type-defs.js validateUrl through @npmcli/config.

Use the CLI parser with no project, browser, DNS, or URL access. Each URL
is only an option value. See check_config.url_cases for get/list/set.
"""

import random

KEYS = ("registry", "https-proxy", "proxy", "init-author-url", "init.author.url")

ADDRESSES = (
    "HTTPS://MiXeD.Invalid:00443/foo/../bar/.", "http:example.invalid",
    "https:////EXAMPLE.INVALID/a/./b//c/..", "HTTP:/EXAMPLE.invalid:080/路径?q=一 二#片 段",
    "http://a.invalid/a%2Fb/%2e/%2E%2e/x",
    "https://test.invalid/a b/\"<>^`{|}[]\\end?test=^`{|}[]\\ok#test=^`{|}[]\\ok",
    "https://test.invalid?raw=1#yes", "https://a.invalid/a///..", "https://a.invalid/.././a/..",
    "https://a.invalid/?a='x'&b=#'x'", "https://a.invalid/#a?#", " https://a.invalid/abc \t\n",
    "https://a.invalid:\t8080/path", "https://a.invalid:", "https://a.invalid:000000",
    "https://a.invalid:65535", "https://a.invalid:65536", "https://a.invalid:+80",
    "ftp://A.INVALID:021/你 好", "wss://A.INVALID:443", "ws://A.INVALID:80", "file:///a b/../c",
    "file://localhost/tmp/pkg#doc", "file:/foo/bar", "file:relative", "file://SRV.INVALID/a b",
    "file:///C|/win/path", "file:C:\\demo\\thing", "file://C:/demo", "file://test.invalid:123/",
    "file://test.invalid:", "foo://UPPER.INVALID/目录/../a#顶", "foo://Host.Invalid:00443/a b",
    "foo://", "foo:/foo:1/../bar", "foo:some path ü<>?a='b' #str", "foo:/a b?raw=foo#abc",
    "git+https://EXAMPLE.INVALID/a/../b#topic", "git://EXAMPLE.INVALID:09418/a b/c",
    "ssh://EXAMPLE.INVALID:22/path#main", "mailto:user@example.invalid",
    "mailto:名 字@example.invalid?subject=js 4", "data:text/plain,a b", "npm:package@1",
    "folder/relative", "//host.invalid/", "abcd:", "https://", "https:", "https://?a",
    "https://example.invalid:#frag", "https://bücher.invalid/straße/包", "https://BÜCHER.invalid/",
    "https://例子.测试/%E4%BD%A0", "https://𝕖𝕩𝕒𝕞𝕡𝕝𝕖.invalid", "https://ＦＯＯ。ｉｎｖａｌｉｄ",
    "https://faß.invalid", "https://☃.invalid", "https://%65xample.invalid",
    "https://%C3%BC.invalid", "https://a%20b.invalid", "https://invalid%.example",
    "http://127.0.0.1:08080", "http://[::1]:80", "http://[2001:0DB8:0000:0:0:0:0:1]:8080/foo",
    "http://[::ffff:192.0.2.1]", "http://[:::]", "http://[fe80::1%25lo0]/", "http://192.0.2.256",
    "http://1.2.3.4.5", "http://192.0.002.001.", "https://name.invalid.", "https://.invalid/",
    "https://a..invalid/", "https://a_b.invalid", "https://-.invalid",
    "http://[2001:db8::1]/q?plus+one=", "http://test.invalid:00080#foo",
    "http://test.invalid/%zz", "https://:8000/", "file://", "git+file:relative path",
    "https://test.invalid:123:456/", "foo://test.invalid:70000/hi",
    "https://test.invalid/a\u0001b", "https://test.invalid/汉 字?q=hé \u007f#😀",
    "https://test.invalid/a..b/././c", "https://test.invalid/a/%2E./b",
    "file://localhost/C:/folder/../../other", "file:////dir/file",
    "https://a.invalid/y?<>\u0001\"#hi", "foo://例字.invalid/路径", "custom:////path/../a",
    "custom:/a/..//c", "foo://host.invalid\\path", "file:///tmp/a#x y?z",
    "https://example.invalid/p\\a?q=x\\y#f\\g", "foo://:/", "http://foo.invalid:0",
    "foo: hello  #hi there", "file:///c:", "file://C:", "file:c|", "file:///C|/..",
    "file:///c:/foo/..", "file:/c:\\A\\.\\b\\..\\..", "file:../relative", "file:/./D|/../next",
    "file://server.invalid/C|/dir/../../up", "file://localhost", "file://localhost:",
    "file://[2001:db8::1]/tmp", "file://caps.invalid", "file:/A|file", "file:./d:/a",
    "file:////C:/../../d", "file://./tmp", "file://../tmp", "file:c:", "http://[::]:",
    "http://[1::2:3:4:5:6:7:8]/", "http://[1:0:0:4:0:0:7:8]:0042",
    "http://[2001:db8::192.0.2.1]/", "http://[fe80::0%lo]/", "http://[::ffff:192.0.02.1]",
    "http://[192.0.2.1]", "http://192.0.2.012", "http://192.0.2.08", "http://192.0.2.1.",
    "http://192.0.2.1..", "https://test.000", "https://.123", "https://test.a9",
    "https://test.0xZZ", "https://test.0x", "https://test.invalid:00999",
    "https://test.invalid:00000080", "https://..", "https://.", "https://%65xample.invalid./",
    "https://A.invalid?abc=123\\a#d\\e", "custom:foo  ?a b#z", "custom:foo   #z",
    "custom://?q=a b", "custom:/--a---", "custom://a:00000", "custom://a:", "custom:////../aa",
    "custom:/..//q", "custom:\\hello world", "custom://A\\B", "wss:HOST.invalid/hello world",
    "https://a.invalid/A,B:C+E=D&F;~_!$'()*@|[x]", "https://a.invalid/ .\\..\\..\\..\\next",
    "https://[2001:DB8:0000:0:0:0:0000:0000]/", "http://192.0.513", "http://3221225985",
    "http://0300.0.02.01", "http://192.0x201", "http://192.0.2.1:00000065535",
    "foo://A%20B.invalid/path", "foo://A%XX.invalid", "foo://a.invalid\u007f/path",
)

# Label boundaries, combining marks, join controls, directions, Hangul
# and conditions under which the URL parser normalizes the whole host.
LABELS = (
    "xn--", "xn--a", "xn--bcher-kva", "xn--bcher-kva-", "xn--ab-", "xn--1", "xn--example",
    "xn--abc", "xn--tda", "xn--_", "xn--ü", "ab--é", "aא", "אa", "aאa", "ا1", "1ا", "א-א", "ä",
    "̈a", "-̈a", "a\u200cb", "ह्\u200dष", "域名", "中国", "mañana", "bücher", "💡", "ΔΟΚΙΜΉ", "Αθήνα",
    "faß", "ß", "ẞ", "☎", "Ｆｏｏ", "壹。贰", "ｵｵｻｶ", "مثال", "إختبار", "δοκιμή", "みんな", "كلمة",
    "مثال١٢", "مثال١2", "ελληνικά", "Русский", "☕\ufe0f", "Å", "\u0001", "abc\u200b", "\u00ad",
    "²", "ª", "℡", "-é-", "سلام", "한글", "한글", "کلمه\u200cای", "مرحبا", "a.שלום", "123.שלום",
    "-abc.שלום", "例え．テスト", "स्\u200dथ", "א1", "1א", "١", "ایران", "א١", "ا1-", "a+é", "a!é", "🎵",
    "ＡＢＣ", "ÖÑE", "é", "é", "á̧", "á̧", "@", "faß.δοκιμή", "%C3%85", "억", "억", "어", "ᅥᆨ",
    "욜", "한", "각", "a각", "각a", "ǻ", "ǻ", "Ǻ", "ȩ́", "ȩ́", "ȩ́", "ä́", "ä́", "ä̧̈",
    "ébȩ́", "Ϊ́", "ΐ", "é̈", "Ǻ̧", "ế", "ßȩ́", "ل\u200d", "a\u200d", "a\u200c",
    "a\u200d\u200c", "aन\u200c", "b्\u200d\u200c", "ह्\u200d\u200c", "ह्\u200d\u200c्",
    "भााह्\u200d\u200c्", "ب\u200cب", "ب\u200cي", "ب\u200c۵", "ب\u200c۵ة", "٠יي\u200c۵ةيةةאرق",
    "١ي", "๑א", "١ا", "١١", "0א", "0ا", "٠a", "אaא", "ب1١", "ب١1", "ب1۵", "ب١۵", "aا", "aא.א",
    "aי\u200c۵", "x.aי", "a\u200db", "क्\u200dक", "क्\u200d\u200dक", "a\u200db\u200d",
    "a\u200dक्\u200d", "क्\u200da\u200d", "क्\u200d.a\u200d", "क्\u200dאa", "क्\u200ca\u200d",
    "क्\u200d-\u200d", "क्\u200d\u200c\u200d", "קְ", "ب\u200cاx", "ب\u200c-ا", "ب\u200c1ا",
    "ب\u200caا", "ب\u200cχا", "ب\u200c-", "ب\u200c1", "ب\u200cא", "ب\u200cאا", "ب\u200c1bب",
    "aب\u200cب", "a\u200cب", "بa\u200cب", "بa\u200cbب", "ب1\u200cب", "ب\u200cبa",
    "ب\u200cب\u200d", "١ب\u200cب", "1ب\u200cب", "1ب\u200dب", "ا\u200cب", "اب\u200cا", "ی\u200c۶م",
    "١\u200cب", "1\u200cب", "123\u200cب", "ب\u200c۴", "ب\u200c۵a", "ب\u200c۵א", "ب\u200c۲ة",
    "ȩ́̀", "ȩ̖́", "각", "각각", "각억", "억각", "억á", "Ą̀", "à̧", "į́", "Ẹ́", "Ḉ", "Ề",
    "ã̂", "ȩ́͜", "आ", "ا", "¹·", "ȩ́.á", "á.ȩ́", "ȩ́x́", "ȩ́ẍ", "ȩ́ṕ", "ȩ́é", "ȩ́ȳ", "ȩ́É",
    "ȩ́û", "ȩ́á̧", "ȩ́ȩ́", "ȩ́x̧́", "ȩ́ᄀ", "ȩ́ᅡ", "ȩ́ᆨ", "ȩ́가", "ȩ́가", "ȩ́억", "ȩ́어ᅡ", "ȩ́Ḉ",
    "ȩ́à̀", "ȩ́à́", "ȩ́A", "ȩ́Ω", "ȩ́αβ", "ȩ́ͅ", "ȩ́́", "ȩ́\u200b", "ȩ́Ｆ", "ȩ́ě", "ȩ́i̇", "ȩ́ė",
    "ȩ́z̧", "ȩ́Q̈", "억a", "억ᅡ", "억ᄀ", "억x́", "억ü", "억ᄀᄀ", "억ᅡᆨ", "억가", "억각", "억x̌",
    "억x́a", "억́", "억ि", "억́i", "역́한", "역.한", "역.á", "역.a", "á.역", "Å.역",
)


def examples():
    for key in KEYS:
        for value in ADDRESSES:
            yield ["--" + key + "=" + value]
        for label in LABELS:
            yield ["--" + key + "=https://" + label + ".invalid/"]


def syllables():
    # A final Jamo may trigger normalization elsewhere in the hostname.
    for first in (0xac00, 0xad50, 0xc5b4, 0xd788):
        for offset in range(28):
            for second in (0x11a7, 0x11a8, 0x11ae, 0x11c2, 0x11c3, 0x1161):
                yield ["--registry=https://" + chr(first+offset) + chr(second) + ".억.invalid/"]


def names(rng):
    pools = (
        "àÉæÅßϐΣσςÀÁabc", "例子中文試𝕖ＦＡ句。數字咖啡", "한국어한글ᆨ각요ᄋ", "مصرعربيةفق٤٣٤۴۵۲ויליא-־٠0",
        "भाषाह्ेि ्ष", "ABCabc.-0123", "\u200d\u200c\ufe0f\u200b\u00ad",
        "\u0300\u0301\u0308\u0307\u0327\u030a\u0334\u0345", "﷽𝘆😄€☕☃☏♥©",
    )
    for pool in pools:
        for _ in range(240):
            chars = pool + rng.choice([pool, pool, "ABC123ab", "0123", pools[4], pools[7], pools[6]])
            label = "".join(rng.choices(chars, k=rng.randint(1,12)))
            yield ["--registry=https://" + label + ".invalid/"]
    for _ in range(1000):
        cp = rng.randrange(128, 0x110000)
        if not 0xd800 <= cp < 0xe000:
            yield ["--registry=https://a-" + chr(cp) + "-b.invalid/"]


def addresses(rng):
    for _ in range(4200):
        scheme = rng.choice(['http', 'HTTPS', 'ftp', 'git+https', 'foo', 'ws', 'file',
                             'x2', 'mailto', 'https', 'file'])
        intro = rng.choice([':/:', ':', '://', ':///', '://', ':\\\\', '/', '://', ':////', ':/'])
        host = rng.choice(['', 'EXAMPLE.INVALID', 'test.invalid.', 'localhost', 'a..b.invalid',
                           '[2001:db8::1]', 'bad host', 'D:', 'c|', '192.0.2.1', '[::1]', '例子.invalid'])
        port = rng.choice(['', '', '', '', ':00080', ':', '::', ':99999', ':000443', ':+01'])
        path = rng.choice(['', '/a', '/..', '///%2e/../.', '/a b', '/.%2e\\a', '/%e9%0a',
                           '/目录/../../c|/..', '/a///b//../c', '/a.b/+ c#', '/a/%2E./b',
                           "/a|b:c;d/{};'=", '/.\\win\\abc', '/目录/..//p', '/data\u0007'])
        query = rng.choice(['', '?q=hey#foo', '?中文=😊', "?a=\u0001\" <'` +b\\#c", '?', '??=#foo?'])
        fragment = rng.choice(['', '#', '#😀 a', '##//ex\\bar?<x>', '#end/./../a'])
        yield ["--registry=" + scheme + intro + host + port + path + query + fragment]


def batches():
    rng = random.Random(20261223)
    for rows, size in ((list(examples()), 2075), (list(syllables()), 672),
                       (list(names(rng)), 3159),
                       (list(addresses(rng)), 4200)):
        if len(rows) != size:
            raise AssertionError(("URL case count", len(rows), size))
        yield rows
