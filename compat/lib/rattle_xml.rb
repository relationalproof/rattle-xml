# Explicit opt-in for the VM linked by build-rattleruby.py. The default
# Nokogiri load shim keeps rejecting HTML and document parsing.
raise LoadError, "RattleXML requires RattleRuby" unless RUBY_ENGINE == "rattleruby"
require "nokogiri"

module RattleXML
  BUILD = Object.new.freeze

  def self.parse(*args)
    raise ArgumentError, "expected exactly one XML string" unless args.length == 1
    input = args[0]
    raise TypeError, "expected XML string" unless input.is_a?(String)
    raise ArgumentError, "parser options are not supported" if block_given?
    rows = __rattle_xml_parse__(input)
    if rows.is_a?(Integer)
      raise Nokogiri::XML::SyntaxError, "invalid or unsupported XML at byte #{rows}"
    end

    document = Nokogiri::XML::Document.new(BUILD, nil, "document", 9, nil, [])
    nodes = []
    rows.each do |row|
      parent = row[1].nil? ? document : nodes[row[1]]
      value = row[2]
      case row[0]
      when :element
        node = Nokogiri::XML::Element.new(BUILD, parent, value, 1, nil, row[3])
      when :text
        node = Nokogiri::XML::Text.new(BUILD, parent, "text", 3, value, [])
      when :cdata
        node = Nokogiri::XML::CDATA.new(BUILD, parent, "#cdata-section", 4, value, [])
      when :pi
        node = Nokogiri::XML::ProcessingInstruction.new(BUILD, parent, row[4], 7, value, [])
      when :comment
        node = Nokogiri::XML::Comment.new(BUILD, parent, "comment", 8, value, [])
      else
        raise "unexpected RattleXML node kind"
      end
      parent.children << node
      nodes << node
    end
    nodes.each { |n| n.children.freeze }
    document.children.freeze
    document
  end
end

module Nokogiri
  def self.XML(*args, &block)
    RattleXML.parse(*args, &block)
  end

  module XML
    class SyntaxError < StandardError
    end

    def self.parse(*args, &block)
      RattleXML.parse(*args, &block)
    end

    class Node
      attr_reader :name, :type, :children, :parent, :document

      def initialize(*args)
        # Legacy constructors and HTML/Loofah subclasses must still fail closed.
        Nokogiri.parse(*args) unless args.length == 6 && args[0].equal?(RattleXML::BUILD)
        @parent = args[1]
        @document = @parent ? @parent.document : self
        @name = args[2].freeze
        @type = args[3]
        @value = args[4]
        @value.freeze if @value
        @fields = {}
        args[5].each { |pair| @fields[pair[0].freeze] = pair[1].freeze }
        @fields.freeze
        @children = []
        freeze
      end

      def element?
        @type == 1
      end

      def text?
        @type == 3
      end

      def cdata?
        @type == 4
      end

      def comment?
        @type == 8
      end

      def processing_instruction?
        @type == 7
      end

      def document?
        @type == 9
      end

      def [](key)
        @fields[key]
      end

      def keys
        @fields.keys
      end

      def element_children
        @children.select { |child| child.element? }
      end

      # Iterative traversal avoids recursion for deeply nested XML.
      def content
        return @value if @value
        result = +""
        pending = @children.reverse
        until pending.empty?
          node = pending.pop
          if node.element?
            node.children.reverse_each { |child| pending << child }
          elsif node.text? || node.cdata?
            result << node.content
          end
        end
        result
      end
      alias_method :text, :content
    end

    class Element < Node
    end

    class Text < Node
    end

    class CDATA < Text
    end

    class ProcessingInstruction < Node
    end

    class Comment < Node
    end

    class Document
      def self.parse(*args, &block)
        Nokogiri.parse(*args) unless self == Nokogiri::XML::Document
        RattleXML.parse(*args, &block)
      end

      def root
        @children.find { |child| child.element? }
      end
    end
  end
end
