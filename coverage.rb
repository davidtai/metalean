# Measure compiler-emitted Zig lines in Debug builds. Requires Zig 0.17.1.
require 'tmpdir'
require 'open3'
require 'set'
Dir.chdir(__dir__)
def run(*cmd)
  system(*cmd) || abort("failed: #{cmd.join(' ')}")
end

def instrument(ir, source)
  data = File.read(ir)
  files = {}
  data.scan(/^!(\d+) = !DIFile\(filename: "([^"]+)", directory: "([^"]*)"/) do |id, path, dir|
    files[id] = true if File.expand_path(path,dir) == File.expand_path(source)
  end
  abort "no debug file for #{source}" if files.empty?
  scopes = {}
  data.scan(/^!(\d+) = (?:distinct )?!DI(?:Subprogram|LexicalBlock(?:File)?)\(.*?file: !(\d+)/) do |id,file|
    scopes[id] = true if files[file]
  end
  lines = {}
  data.scan(/^!(\d+) = !DILocation\(line: (\d+), .*?scope: !(\d+)/) do |id,line,scope|
    lines[id] = line.to_i if scopes[scope] && line.to_i > 0
  end
  emitted = Set.new
  File.open(ir,'w') do |out|
    # LLVM puts the location after the closing bracket of a switch.
    data.gsub!(/^  switch [^\n]*\[\n[^\]]*\], !dbg !\d+/) { |inst| inst.tr("\n"," ") }
    data.each_line do |ins|
      id = ins[/!dbg !(\d+)/,1]
      if lines[id] && ins.start_with?('  ') && !ins.include?(' = phi ')
        emitted << lines[id]
        out.puts "  call void @ql_line(i32 #{lines[id]})"
      end
      out.write(ins)
    end
    out.puts 'declare void @ql_line(i32)'
  end
  abort "empty inventory for #{source}" if emitted.empty?
  emitted
end

Dir.mktmpdir do |d|
  File.write("#{d}/trace.c", <<~C)
    #include <stdio.h>
    void ql_line(unsigned n) {
      static unsigned char seen[65536];
      if(n < sizeof seen && !seen[n]) {
        seen[n]=1;
        fprintf(stderr,"QL_LINE %u\\n",n);
      }
    }
  C
  ['root.zig'].each do |source|
    ir = "#{d}/program.ll"
    exe = "#{d}/program"
    run('zig','test','tests.zig','-fllvm','-fno-emit-bin',"-femit-llvm-ir=#{ir}")
    emitted = instrument(ir,source)
    run('zig','build-exe',ir,"#{d}/trace.c",'-lc','-fcompiler-rt',"-femit-bin=#{exe}")
    _,err,status = Open3.capture3(exe)
    abort err unless status.success?
    hit = err.scan(/QL_LINE (\d+)$/).flatten.map(&:to_i).to_set
    printf "%s: %d/%d (%.2f%%), missed %s\n",source,hit.size,emitted.size,100.0*hit.size/emitted.size,(emitted-hit).to_a.inspect
    abort 'below 95% line coverage' if hit.size*100 < emitted.size*95
  end
end
