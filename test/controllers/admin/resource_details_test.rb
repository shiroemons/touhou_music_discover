# frozen_string_literal: true

require 'test_helper'

module Admin
  class ResourceDetailsTest < ActionDispatch::IntegrationTest
    include AdminCatalogFactory

    test 'names every attribute and relation in Japanese' do
      I18n.with_locale(:ja) do
        Resource.all.each do |resource|
          model = resource.model_class
          attributes = (resource.attributes_for_detail + resource.attributes_for_form).uniq
          relations = model.reflect_on_all_associations.map(&:name).reject { resource.hidden_relation?(it) }

          assert_empty attributes.reject { translated_attribute?(model, it) }, resource.key
          assert_empty relations.reject { I18n.exists?("admin.relations.labels.#{it}") }, resource.key
        end
      end
    end

    test 'shows the name of a fixed value instead of what is stored' do
      original = create_admin_original_song('DETAIL-001', original_code: 'DETAIL').original
      artist = MasterArtist.create!(name: 'Detail Artist', key: 'detail', streaming_type: 'apple_music')

      { ['originals', original] => Original::TYPE_LABELS.fetch(original.original_type.to_sym), ['master_artists', artist] => 'Apple Music' }.each do |(key, record), label|
        get admin_resource_url(key, record)

        assert_response :success
        assert_select '.adm-detail td', text: label
      end
    end

    private

    def translated_attribute?(model, attribute)
      [model.model_name.i18n_key, 'common'].any? { I18n.exists?("admin.attributes.#{it}.#{attribute}") }
    end
  end
end
