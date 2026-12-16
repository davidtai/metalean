require_relative 'category'
module MetaLean
  EXTENSION = '.metal'
  def self.sources
    Dir['src/metal/*.metal']
  end
  def self.source_path(file)
    "src/metal/#{file}"
  end
  def self.classify(kind, op, text)
    group = category(kind, op)
    return group unless group == 'call'
    return 'cast' if text.split('(',2).first.to_s.match?(/Cast$|^@as$|^@truncate$/)
    group
  end
end
