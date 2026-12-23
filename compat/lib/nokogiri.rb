# Only put compat/lib on RattleRuby's load path when opting into this adapter.
raise LoadError, "RattleXML compatibility requires RattleRuby" unless RUBY_ENGINE == "rattleruby"

module Nokogiri
  # Loofah selects the HTML4 classes when Gumbo is unavailable.
  def self.uses_gumbo?
    false
  end

  def self.uses_libxml?
    false
  end

  def self.jruby?
    false
  end

  def self.parse(*args)
    raise NotImplementedError, "RattleXML does not support document parsing yet"
  end

  class << self
    alias_method :XML, :parse
    alias_method :HTML, :parse
    alias_method :HTML4, :parse
  end

  module XML
    # Loofah can enter through either Document.parse or Document.new
    # before constructing a fragment. Both paths must reject input.
    class Node
      def self.parse(*args)
        Nokogiri.parse(*args)
      end

      def initialize(*args)
        Nokogiri.parse(*args)
      end
    end

    class Document < Node
    end

    class DocumentFragment < Node
    end
  end

  module HTML4
    class Document < XML::Document
    end

    class DocumentFragment < XML::DocumentFragment
    end
  end
  HTML = HTML4
end
