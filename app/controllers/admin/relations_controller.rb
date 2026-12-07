# frozen_string_literal: true

module Admin
  class RelationsController < BaseController
    class AmbiguousMatch < StandardError; end

    before_action :authenticate_admin_if_configured
    before_action :set_resource_config
    before_action :set_record
    before_action :set_relation_section

    def create
      related_record = find_related_record!(params.expect(:related_query).to_s.strip)
      collection = @record.public_send(@relation_section.name)

      collection << related_record unless collection.exists?(related_record.id)

      redirect_to admin_resource_path(@resource_config.key, @record), notice: t('admin.relations.create_success')
    rescue ActiveRecord::RecordNotFound => e
      redirect_to admin_resource_path(@resource_config.key, @record), alert: t('admin.relations.record_not_found', message: e.message)
    rescue AmbiguousMatch => e
      redirect_to admin_resource_path(@resource_config.key, @record), alert: e.message
    end

    def destroy
      related_record = @relation_section.reflection.klass.find(params.expect(:related_id))

      @record.public_send(@relation_section.name).delete(related_record)
      redirect_to admin_resource_path(@resource_config.key, @record), notice: t('admin.relations.destroy_success')
    end

    private

    def set_resource_config
      @resource_config = Admin::Resource.find!(params[:resource])
    end

    def set_record
      @record = @resource_config.model_class.find(params.expect(:id))
    end

    def set_relation_section
      association = params.expect(:association)
      reflection = @resource_config.model_class.reflect_on_association(association.to_sym)
      raise ActiveRecord::RecordNotFound, "Unknown relation: #{association}" if reflection.blank?

      @relation_section = Admin::RelationSection.new(resource_config: @resource_config, record: @record, reflection:)
      raise ActiveRecord::RecordNotFound, "Relation is not editable: #{association}" unless @relation_section.editable?
    end

    def find_related_record!(query)
      raise ActiveRecord::RecordNotFound, t('admin.relations.blank_query') if query.blank?

      related_resource = @relation_section.associated_resource
      related_class = @relation_section.reflection.klass

      related_class.find_by(related_class.primary_key => query) ||
        only_match(related_resource.exact_match(related_class.all, query), query) ||
        only_match(related_resource.search(related_class.all, query), query) ||
        raise(ActiveRecord::RecordNotFound, query)
    end

    # 検索は部分一致なので、先頭の1件を選ぶと無関係なレコードが黙って紐づく。
    def only_match(scope, query)
      records = scope.limit(2).to_a
      return records.first unless records.many?

      raise AmbiguousMatch, t(
        'admin.relations.ambiguous_query',
        query:,
        count: scope.count
      )
    end
  end
end
