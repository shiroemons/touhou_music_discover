# frozen_string_literal: true

require 'active_support/core_ext/file/atomic'
require 'csv'
require 'fileutils'
require 'tmpdir'

class ExportFile
  def self.write(path, &)
    directory = File.dirname(path)
    FileUtils.mkdir_p(directory)
    # 生成先と同じファイルシステムで置換し、生成中に例外が起きても一時ファイルを掃除する。
    Dir.mktmpdir('.export-', directory) do |temporary_directory|
      File.atomic_write(path.to_s, temporary_directory, &)
    end
  end

  def self.tsv(path)
    write(path) { |file| yield CSV.new(file, col_sep: "\t") }
  end
end
