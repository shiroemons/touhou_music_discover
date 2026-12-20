# frozen_string_literal: true

module Admin
  module Resources
    module NavigationHelper
      def admin_active_filters?(resource_config, active_filters, filters: nil)
        params[:q].present? || resource_config.non_default_filters?(active_filters, filters: filters || resource_config.filters)
      end

      def admin_infinite_scroll?
        params[:scroll].to_s != 'pagination'
      end

      # 今の画面の条件を一部だけ変えた URL。url_for に直接渡すと、クエリの host や protocol が
      # リンク先の指定として解釈されて外部へ飛ばせるため、必ず params: で渡す。
      def admin_current_path(**changes)
        url_for(only_path: true, params: request.query_parameters.merge(changes).compact)
      end

      def admin_clear_filters_path(resource_config)
        query = { scroll: ('pagination' unless admin_infinite_scroll?), view: resource_config.list.view(params[:view]) }

        admin_resources_path(resource_config.key, query.compact)
      end

      def admin_infinite_scroll_next_url(pagy, **changes)
        return if pagy.next.blank?

        admin_current_path(page: pagy.next, scroll: 'infinite', **changes)
      end

      def admin_resource_actions(resource_config, record: nil)
        resource_config.actions.select do |action|
          next record&.album_id.present? && StreamingAlbumReview.options(record).any? if action.action_class_name == 'ReviewStreamingAlbum'

          record.present? ? action.member? : action.collection?
        end
      end
    end
  end
end
