require "active_support"
require "action_view/helpers/text_helper"

class TestView
  include ActionView::Helpers::TextHelper
end

def must_reject
  yield
  raise "unexpected success without a parser"
rescue NotImplementedError => error
  raise error unless error.message == "RattleXML does not support document parsing yet"
  puts "rejected"
end

raise "unexpected parser" if Nokogiri.uses_libxml? || Loofah.html5_support?
raise "unexpected vendor" unless Rails::HTML::Sanitizer.best_supported_vendor == Rails::HTML4::Sanitizer

view = TestView.new
input = "<p>hello</p>"
must_reject { view.sanitize(input) }
must_reject { view.strip_tags(input) }
must_reject { view.strip_links(input) }
must_reject { view.simple_format(input) }
must_reject { Loofah.xml_document(input) }
must_reject { Loofah.xml_fragment(input) }
must_reject { Loofah.html4_document(input) }
must_reject { Loofah.html4_fragment(input) }
must_reject { Nokogiri.XML(input) }
must_reject { Nokogiri.HTML(input) }
