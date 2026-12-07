# frozen_string_literal: true

require 'test_helper'

# サービスは devbox.json の番号で起動し、状態の確認や孤児の掃除は justfile と scripts の既定値を見る。
# 番号がずれると、起動しているのに見つからない、別のプロジェクトのプロセスを調べる、といったことが起きる。
class PortDefaultsTest < ActiveSupport::TestCase
  DEFAULT_PATTERN = /\b(PGPORT|REDIS_PORT|WORKTREE_SOURCE_PORT)(?::-| )(\d+)/
  FILES = %w[justfile scripts/kill_orphan_ports scripts/with_source_db_lock scripts/worktree_copy_db scripts/worktree_list].freeze

  test 'DB と Redis の既定のポートは devbox.json と一致する' do
    env = JSON.parse(Rails.root.join('devbox.json').read).fetch('env')
    expected = env.slice('PGPORT', 'REDIS_PORT').merge('WORKTREE_SOURCE_PORT' => env.fetch('PGPORT'))

    FILES.each do |file|
      defaults = Rails.root.join(file).read.scan(DEFAULT_PATTERN)

      assert_not_empty defaults, file
      defaults.each { |name, port| assert_equal expected.fetch(name), port, "#{file} の #{name}" }
    end

    assert_equal "redis://localhost:#{env.fetch('REDIS_PORT')}", env.fetch('REDIS_URL')
  end

  test '他のプロジェクトも使う標準のポートは使わない' do
    env = JSON.parse(Rails.root.join('devbox.json').read).fetch('env')

    assert_not_equal '5432', env.fetch('PGPORT')
    assert_not_equal '6379', env.fetch('REDIS_PORT')
  end
end
