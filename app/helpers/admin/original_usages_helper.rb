# frozen_string_literal: true

module Admin
  module OriginalUsagesHelper
    def usage_tracks(list_count) = t('admin.usage.tracks', number: number_with_delimiter(list_count.count))

    # 片方を切り替えても、もう片方の選び方は変えない。初期表示の値は URL に入れない。
    def usage_switch(name, selected)
      choices = OriginalUsagesController::CHOICES
      links = choices.fetch(name).map do |value|
        query = selected.merge(name => value).reject { |key, chosen| chosen == choices.fetch(key).first }
        link_to t("admin.usage.#{name}.#{value}"), admin_original_usage_path(query), aria: { current: ('page' if selected[name] == value) }
      end

      tag.nav(safe_join(links), class: 'adm-seg', aria: { label: t("admin.usage.#{name}.heading") })
    end

    # 上位だけを原曲順に並べても、抜けた曲があって順番に見られない。原曲順では全部の原曲を出す。
    def usage_chart(selected)
      return 'works' if selected[:by] == :works

      selected[:order] == :original ? 'all_songs' : 'top_songs'
    end

    # 行き先の一覧の件数と必ず一致する数字。一致をテストで確かめられるように、数を属性にも持たせる。
    def usage_count_link(list_count, **, &)
      link_to(list_count.href, data: { usage_count: list_count.count }, **, &)
    end

    # 棒には見える最小の幅がある。0曲では描かず、1曲でもある行と見分けられるようにする。
    def usage_bar(list_count, largest)
      tag.span(class: 'adm-meter', aria: { hidden: true }) do
        tag.i(style: "--v: #{(list_count.count.to_f / largest).round(4)}") if list_count.any?
      end
    end

    # 読み上げでは、開いた中の原曲の一覧が同じことを伝える。
    def usage_cells(songs)
      cells = songs.map { |song| tag.i(data: { level: song.level }, title: "#{song.record.title} #{usage_tracks(song.tracks)}") }
      tag.span(safe_join(cells), class: 'adm-usage-cells', aria: { hidden: true })
    end

    def usage_level_labels
      ranges = OriginalUsage::LEVELS.each_cons(2).map { |from, upto| t('admin.usage.legend.range', from:, to: upto - 1) }
      ['0', *ranges, t('admin.usage.legend.over', from: OriginalUsage::LEVELS.last)]
    end

    def usage_type_label(type) = type ? Original::TYPE_LABELS.fetch(type.to_sym) : t('admin.shared.blank')
  end
end
