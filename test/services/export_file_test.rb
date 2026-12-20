# frozen_string_literal: true

require 'test_helper'
require 'tmpdir'

class ExportFileTest < ActiveSupport::TestCase
  test 'タブと改行と引用符が往復する' do
    Dir.mktmpdir do |directory|
      path = File.join(directory, 'output.tsv')
      row = ['0012345678901', "名前\t\"引用\"\n続き", nil]

      ExportFile.tsv(path) { |csv| csv << row }

      assert_equal [row], CSV.read(path, col_sep: "\t")
      assert_equal ['output.tsv'], Dir.children(directory)
    end
  end

  test '途中例外で前の正常ファイルを保持し一時ファイルを掃除する' do
    Dir.mktmpdir do |directory|
      path = File.join(directory, 'output.json')
      File.write(path, '[]')

      assert_raises(RuntimeError) do
        ExportFile.write(path) do |file|
          file.write('[{')
          raise '出力失敗'
        end
      end

      assert_equal '[]', File.read(path)
      assert_equal ['output.json'], Dir.children(directory)
      ExportFile.write(path) { it.write('[1]') }

      assert_equal '[1]', File.read(path)
      assert_equal ['output.json'], Dir.children(directory)
    end
  end
end
