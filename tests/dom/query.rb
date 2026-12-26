# Run unchanged on both engines. Every element has a distinct id, so
# comparing ids also compares document order and duplicate suppression.
require "nokogiri"

def compare(node, css, paths)
  paths.each do |path|
    set = css ? node.css(path) : node.xpath(path)
    first = css ? node.at_css(path) : node.at_xpath(path)
    raise "wrong first" unless first.equal?(set.first)
    raise "wrong document" unless set.document.equal?(node.document)
    raise "length" unless set.length == set.size
    raise "last" unless set.last.equal?(set[-1])
    raise "empty" unless set.empty? == first.nil?
    ids = set.map { |element| element["id"] }
    puts "query #{path}"
    puts set.class.name
    puts ids.join(",")
    puts set.text
  end
end

doc = Nokogiri.XML("<?go now?><r id='root'><a id='one' class='red blue' data-x='a &amp; b'>" +
  "A<a id='two' class='red'><b id='42' class='blue&#9;red'>B</b></a>" +
  "<b id='three' class='redder'>C</b><!--b--><![CDATA[D]]></a>" +
  "<a id='four' class='infrared' data-x=''/><b id='five'/>" +
  "<茶 id='六' 產地='台灣'>茶</茶><a.b id='dot'/></r>")
compare(doc, true, ["*", "r", "r > *", "r a", "a > b", "a b", "a a > b", "a > a > b",
  "a.red", ".blue.red", "#one", "#42", "a#one.red[data-x]", "[id=42]", "[class]",
  "a[data-x='']", "[data-x = \"a & b\"]", "a[class='red blue']", "r>a.red b.blue",
  "a  >  b", "a.missing", "茶[產地='台灣']", "missing *", "a[id=one]",
  "a[class^='red']", "a[class$='red']", "a[class*='red']", "a[class~='red']",
  "#five, #one, #42", "a.red, b.blue, #five", "b, a > b",
  "a + b", "a ~ b", "a + a", "a + a + b", "a ~ 茶", "a+b, b+茶", "r > a + a ~ b", "a.red + b",
  ":first-child", ":last-child", ":only-child", ":empty",
  "a:first-child", "b:last-child", "r > :first-child", "r > :last-child", "r > :empty", "a > :only-child"])
compare(doc, false, ["*", "r", "/r", "/r/*", "//a", "//a//b", "/r/a/b", ".//b", "./r/a",
  "//a[@id]", "//a[@id = 'one'][@class]", "//*[@data-x='']", "//*[@data-x=\"a & b\"]",
  "//a[@class='red blue']/a/b", "//a.b", "//茶[@產地='台灣']", "//missing", "//a//missing",
  "//b | //a[@id='one']", "/r/b | /r/a/a/b | /r/a/b", "//a[@id='four'] | //a[@id='four']",
  "//a[1]", "//a[2]", "//a[last()]", "//a[ last ( ) ]", "//a[0]", "/r/*[1]", "/r/*[last()]",
  "//a[@class][1]", "//a[2][@id='four']", "//a[1][@id='four']", "/r/a[1]/b[last()]",
  "//*[contains(@class, 'red')]", "//*[contains(@class, '')]", "//*[starts-with(@class, 'red')]",
  "//*[starts-with(@class, '')]", "//*[not(@class)]", "//*[not(@class='redder')]",
  "//*[not(contains(@class, 'red'))]", "//*[not(starts-with(@class, 'red'))]",
  "//*[not(contains(@class, ''))]", "//a[contains(@class, 'red')][last()]",
  "//*[text()]", "//*[text()='A']", "//*[text()='D']", "//*[contains(text(), 'A')]",
  "//*[contains(text(), 'D')]", "//*[starts-with(text(), 'B')]", "//*[not(text())]",
  "//*[not(text()='B')]", "//*[not(contains(text(), 'A'))]", "//a[contains(text(), '')]"])
branch = doc.root.element_children.first
compare(branch, true, ["a", "*", "#one", "#five", "a b", "a > b", "b", "a + b", "a ~ b"])
compare(branch, false, ["b", "./b", ".//b", "//b", "/r/b", "a/b", ".//*", ".//a", "a//b",
  ".//b[1]", ".//b[last()]", "./*[1]", "./*[last()]"])
raise "identity" unless branch.equal?(doc.at_css("#one"))
raise "identity" unless doc.at_xpath("//b").equal?(branch.at_css("b"))
raise "text context" unless branch.children.first.css("*").empty?
raise "absolute from text" unless branch.children.first.at_xpath("/r").equal?(doc.root)

deep = Nokogiri.XML("<n>" * 256 + "茶" + "</n>" * 256)
raise "overlapping ancestors" unless deep.css("n n").length == 255
raise "overlapping ancestors" unless deep.xpath("//n//n").length == 255
