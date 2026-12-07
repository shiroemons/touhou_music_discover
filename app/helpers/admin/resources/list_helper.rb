# frozen_string_literal: true

module Admin
  module Resources
    # 一覧のセル。値の読み方は Admin::Rows、見せ方は Column#type で決まる。
    module ListHelper
      def admin_list_cell(resource_config, rows, record, column)
        content = column.type == :title ? admin_title_cell(resource_config, rows, record, column) : admin_value_cell(rows, record, column)

        tag.td(content, data: { type: column.type, hide: column.hide, label: admin_column_label(column) })
      end

      # states は { spotify: :delivered, ... }
      def admin_delivery_chips(states, plain: false)
        chips = Admin::StreamingService.all.map { |service| admin_service_chip(service, states.fetch(service.key)) }

        tag.span(safe_join(chips), class: ['adm-svcs', ('adm-svcs--plain' if plain)])
      end

      # 形と読み上げの文言で状態を伝え、色には頼らない。
      def admin_service_chip(service, state, large: false)
        description = t("admin.delivery.#{state}", service: service.label)

        tag.span(class: ['adm-svc', ('adm-svc--lg' if large)], title: description, data: { svc: service.initial.downcase, state: }) do
          safe_join([tag.span(description, class: 'adm-vh'), tag.span(service.initial, aria: { hidden: true })])
        end
      end

      def admin_jacket(url, size: nil)
        classes = ['adm-jk', ("adm-jk--#{size}" if size)]
        return tag.span(class: [*classes, 'adm-jk--none'], aria: { hidden: true }) if url.blank?

        tag.span(class: classes) { tag.img(src: url, alt: '', loading: 'lazy', decoding: 'async') }
      end

      private

      def admin_value_cell(rows, record, column)
        value = rows.value(record, column.name)

        case column.type
        when :delivery then admin_delivery_chips(value, plain: true)
        when :missing then admin_missing_cell(record, value)
        when :songs then admin_songs_cell(value)
        when :ratio then admin_ratio_cell(*value)
        when :number then admin_number_cell(record, column, value)
        when :date then value&.to_date&.iso8601
        when :link then admin_link_cell(value)
        else value.presence
        end
      end

      def admin_title_cell(resource_config, rows, record, column)
        name = rows.value(record, column.name).presence || t('admin.shared.blank')
        sub = rows.sub(record)

        tag.span(class: 'adm-title') do
          safe_join(
            [
              (admin_jacket(rows.image_url(record)) if column.image),
              tag.span(class: 'adm-title-copy') do
                safe_join(
                  [
                    link_to(name, admin_resource_path(resource_config.key, record), class: 'adm-title-link', title: name),
                    (tag.small(sub, class: 'adm-title-sub') if sub.present?)
                  ]
                )
              end
            ]
          )
        end
      end

      def admin_missing_cell(album, count)
        return if count.zero?

        link_to t('admin.lists.missing_original_songs', count:),
                admin_track_original_song_assignments_path(album: album.jan_code),
                class: 'adm-badge adm-badge--warn',
                title: t('admin.lists.assign_original_songs')
      end

      def admin_songs_cell(titles)
        return tag.span(t('admin.lists.no_original_songs'), class: 'adm-badge adm-badge--warn') if titles.empty?

        rest = titles.size - 1
        tag.span(class: 'adm-songs', title: titles.join("\n")) do
          safe_join([tag.span(titles.first), (tag.span(t('admin.lists.more_songs', count: rest), class: 'adm-faint') if rest.positive?)].compact, ' ')
        end
      end

      def admin_ratio_cell(fetched, total)
        return number_with_delimiter(fetched) if fetched >= total

        tag.span("#{fetched} / #{total}", class: 'adm-badge adm-badge--warn', title: t('admin.lists.tracks_shortage', count: total - fetched))
      end

      def admin_number_cell(record, column, value)
        return if value.nil?

        text = value.is_a?(Integer) ? number_with_delimiter(value) : number_with_precision(value, precision: 2)
        return text if column.to.blank? || value.zero?

        resource, filter = column.to
        link_to text, admin_resources_path(resource, filters: { filter => record.id }), class: 'adm-link'
      end

      def admin_link_cell(url)
        return unless url.to_s.start_with?('http')

        link_to url, target: '_blank', rel: 'noopener', title: t('admin.lists.open_service') do
          safe_join([tag.span(t('admin.lists.open_service'), class: 'adm-vh'), admin_icon(:box_arrow_up_right)])
        end
      end
    end
  end
end
