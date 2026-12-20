require "./src/logging"

class Host
  attr_reader :name

  def initialize host
    @name = host
  end

  def plugins
    @plugins ||= Plugin.read_plugins self
  end

  def exist?
    File.exist? path
  end

  def path
    File.join(Config.base_dir, @name)
  end

  def link
    "/#{@name}"
  end

  def to_s
    @name
  end

  def [] key
    plugins.find { it.to_s == key }
  end

  def has_key? key
    plugins.any? { it.to_s == key }
  end
  alias_method :has_plugin?, :has_key?
end

class Plugin
  attr_reader :name, :instances, :host
  include Logging

  def self.read_plugins host
    @@logger.debug "Building plugin tree for #{host}"
    plugins = {}
    Dir["*", base: host.path].each do |plugindir|
      name, instance = Plugin.split_dirname plugindir
      plugins[name] ||= []
      plugins[name] << instance
    end

    plugins.map do |p, i|
      Plugin.new host, p, i
    end
  end

  # given a name like disk-dma-0 returns ["disk", "dma-0"]
  def self.split_dirname dirname
    dirname.split("-", 2)
  end

  def initialize host, name, instances
    @name = name
    @host = host
    @instances = instances.map { PluginInstance.new self, it }
  end

  alias_method :to_s, :name

  def link
    File.join(@host.link, @name)
  end

  def [] key
    instances.find { it.to_s == key }
  end

  def has_key? key
    instances.any? { it.to_s == key }
  end
  alias_method :has_instance?, :has_key?

  # the yaml for a type, including the overrides of this plugin
  def yaml type
    @yaml ||= {}
    @yaml[type] ||= begin
      type_path = File.join(Config.graph_config_dir, "types", "#{type}.yaml")
      plugin_path = File.join(Config.graph_config_dir, "plugins", "#{self}.yaml")
      options = { symbolize_names: true, freeze: true }

      base = YAML.load_file(type_path, **options) if File.exist? type_path
      override = YAML.load_stream(File.read(plugin_path), filename: plugin_path, **options).find { it[:type] == type } if File.exist? plugin_path
      { **base, **override }.freeze
    end
  end

  def plugin
    self
  end

end

class PluginInstance
  attr_reader :name, :plugin, :host

  def initialize plugin, instance_name
    @name = instance_name
    @host = plugin.host
    @plugin = plugin
    @instance = self
  end

  def files
    @files || (@files = Dir["*.rrd", base: path].map { RRDFile.new it, self })
  end

  def dir
    @plugin.name + ("-#{@name}" if @name).to_s
  end
  alias_method :fullname, :dir
  
  def to_s
    @name || @plugin.name
  end

  def link
    File.join(@plugin.link, to_s)
  end

  def path
    File.join(@host.path, dir)
  end

  def [] key
    files.find { it.to_s == key || it.chomp == key }
  end

  def has_key? key
    files.any? { it.to_s == key || it.chomp == key }
  end
  alias_method :has_file?, :has_key?

  def instance
    self
  end

end

class RRDFile
  attr_reader :name, :plugin, :host, :instance

  def initialize name, instance
    @name = name
    @instance = instance
    @host = instance.host
    @plugin = instance.plugin
  end

  def to_s
    @name
  end

  def chomp
    @name.chomp(".rrd")
  end

  def path
    File.join(@instance.path, @name)
  end

  def link
    File.join(@instance.link, @name)
  end

  def type
    chomp.split("-", 2).first
  end

  def type_instance
    chomp.split("-", 2).second
  end

  def graph = Graph.new(@instance, type, [self])

end
