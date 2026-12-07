# frozen_string_literal: true

module Admin
  class Resource
    include ActiveModel::Model

    DEFAULT_ITEMS = 50
    FORM_ASSOCIATION_SELECT_LIMIT = 500
    FORM_ASSOCIATION_AUTOCOMPLETE_LIMIT = 50
    READONLY_EXTERNAL_ID_ATTRIBUTES = %w[
      apple_music_id
      browse_id
      line_music_id
      playlist_id
      spotify_id
      spotify_user_id
      video_id
    ].freeze
    INDEX_ATTRIBUTE_LABEL_OVERRIDES = {
      'album_id' => :jan_code,
      'track_id' => :track_reference,
      'spotify_track_id' => :spotify_track_reference,
      'spotify_album_id' => :spotify_album_reference,
      'apple_music_album_id' => :apple_music_album_reference,
      'line_music_album_id' => :line_music_album_reference,
      'ytmusic_album_id' => :ytmusic_album_reference
    }.freeze
    # 手で登録するのはマスタだけ。ほかは取り込みで作られるため、一覧に新規作成のボタンを置かない。
    HAND_MADE_KEYS = %w[circles originals original_songs master_artists].freeze

    attr_accessor :key, :model_class_name, :index_attributes, :detail_attributes, :form_attributes,
                  :search_attributes, :search_scope, :filter_definitions, :includes, :hidden_relations,
                  :default_order, :action_class_names, :readonly_attributes, :identifier_attributes
    attr_writer :sortable_attributes

    delegate :count, :primary_key, to: :model_class

    class << self
      def all
        @all ||= build_resources
      end

      def keys
        all.map(&:key)
      end

      def route_constraint
        Regexp.union(keys)
      end

      def find!(key)
        all.find { |resource| resource.key == key.to_s } || raise(ActiveRecord::RecordNotFound, "Unknown admin resource: #{key}")
      end

      def find_by_model_class(model_class)
        all.find { |resource| resource.model_class == model_class }
      end

      # 配信モデルの is_touhou スコープは eager_load を使い、一覧で読み込む列の指定が効かなくなるため使わない。
      def touhou_scope(scope, value)
        return scope unless value.in?(%w[true false])

        column_names = scope.klass.column_names
        if column_names.include?('is_touhou') then scope.where(is_touhou: value)
        elsif column_names.include?('track_id') then scope.where(track_id: Track.where(is_touhou: value).select(:id))
        else
          scope.where(album_id: Album.unscoped.where(is_touhou: value).select(:id))
        end
      end

      def streaming_album_track_status_scope(scope, association_name, value)
        return scope if value.blank?

        model_class = scope.klass
        reflection = model_class.reflect_on_association(association_name)
        return scope if reflection.blank?

        album_table = model_class.quoted_table_name
        track_table = reflection.klass.quoted_table_name
        album_primary_key = "#{album_table}.#{model_class.connection.quote_column_name(model_class.primary_key)}"
        track_primary_key = "#{track_table}.#{reflection.klass.connection.quote_column_name(reflection.klass.primary_key)}"
        total_tracks = "#{album_table}.#{model_class.connection.quote_column_name(:total_tracks)}"
        track_count = "COUNT(#{track_primary_key})"

        matching_ids = model_class
                       .unscoped
                       .left_joins(association_name)
                       .group(album_primary_key)

        matching_ids = case value
                       when 'missing'
                         matching_ids.having("#{track_count} = 0")
                       when 'incomplete'
                         matching_ids.having("#{total_tracks} > 0 AND #{track_count} > 0 AND #{track_count} < #{total_tracks}")
                       when 'complete'
                         matching_ids.having("#{total_tracks} > 0 AND #{track_count} >= #{total_tracks}")
                       else
                         return scope
                       end

        scope.where(model_class.primary_key => matching_ids.select(model_class.primary_key))
      end

      def track_original_songs_count_scope(scope, value)
        return scope if value.blank?

        tracks_table = Track.quoted_table_name
        original_songs_table = OriginalSong.quoted_table_name
        track_primary_key = "#{tracks_table}.#{Track.connection.quote_column_name(Track.primary_key)}"
        original_song_primary_key = "#{original_songs_table}.#{OriginalSong.connection.quote_column_name(OriginalSong.primary_key)}"
        original_songs_count = "COUNT(#{original_song_primary_key})"

        matching_ids = Track
                       .unscoped
                       .left_joins(:original_songs)
                       .group(track_primary_key)

        matching_ids = case value
                       when 'none'
                         matching_ids.having("#{original_songs_count} = 0")
                       when 'present'
                         matching_ids.having("#{original_songs_count} > 0")
                       when 'multiple'
                         matching_ids.having("#{original_songs_count} > 1")
                       else
                         return scope
                       end

        scope.where(Track.primary_key => matching_ids.select(Track.primary_key))
      end

      def spotify_track_audio_feature_order(scope)
        scope
          .left_joins(:track, :spotify_track)
          .reorder(
            Arel.sql("#{Track.quoted_table_name}.#{Track.connection.quote_column_name(:jan_code)} DESC"),
            Arel.sql("#{SpotifyTrack.quoted_table_name}.#{SpotifyTrack.connection.quote_column_name(:disc_number)} ASC NULLS LAST"),
            Arel.sql("#{SpotifyTrack.quoted_table_name}.#{SpotifyTrack.connection.quote_column_name(:track_number)} ASC NULLS LAST"),
            Arel.sql("#{SpotifyTrackAudioFeature.quoted_table_name}.#{SpotifyTrackAudioFeature.connection.quote_column_name(:spotify_id)} ASC")
          )
      end

      def spotify_track_audio_feature_search(scope, pattern)
        scope
          .left_joins(:track, spotify_track: :spotify_album)
          .where(
            <<~SQL.squish,
              #{SpotifyTrackAudioFeature.quoted_table_name}.#{SpotifyTrackAudioFeature.connection.quote_column_name(:spotify_id)} ILIKE :query OR
              #{SpotifyTrackAudioFeature.quoted_table_name}.#{SpotifyTrackAudioFeature.connection.quote_column_name(:analysis_url)} ILIKE :query OR
              #{Track.quoted_table_name}.#{Track.connection.quote_column_name(:isrc)} ILIKE :query OR
              #{Track.quoted_table_name}.#{Track.connection.quote_column_name(:jan_code)} ILIKE :query OR
              #{SpotifyTrack.quoted_table_name}.#{SpotifyTrack.connection.quote_column_name(:name)} ILIKE :query OR
              #{SpotifyAlbum.quoted_table_name}.#{SpotifyAlbum.connection.quote_column_name(:name)} ILIKE :query
            SQL
            query: pattern
          )
      end

      def associated_search(scope, pattern, associations:, columns:)
        model_class = scope.klass
        # 一覧のスコープに直接 JOIN すると、サークルや配信データが複数あるレコードが行数分だけ重複する。
        matching_ids = model_class
                       .unscoped
                       .left_joins(*associations)
                       .where(associated_search_clause(model_class.connection, columns), query: pattern)

        scope.where(model_class.primary_key => matching_ids.select(model_class.primary_key))
      end

      private

      def build_resources
        album_preview_includes = %i[circles spotify_album apple_music_album ytmusic_album line_music_album]
        album_index_includes = [
          :circles,
          :tracks,
          :spotify_album,
          :apple_music_album,
          :ytmusic_album,
          { line_music_album: :line_music_tracks }
        ]
        touhou_filter = lambda {
          {
            key: 'touhou',
            label_key: 'admin.filters.touhou.label',
            include_blank: true,
            options: [
              %w[true 東方のみ],
              %w[false 東方以外]
            ],
            apply: ->(scope, value) { Admin::Resource.touhou_scope(scope, value) }
          }
        }
        track_status_filter = lambda { |association_name|
          {
            key: 'track_status',
            label_key: 'admin.filters.track_status.label',
            include_blank: true,
            options: [
              %w[missing 曲が1つもない],
              %w[incomplete 曲が足りない],
              %w[complete 取得済み]
            ],
            apply: lambda { |scope, value|
              Admin::Resource.streaming_album_track_status_scope(scope, association_name, value)
            }
          }
        }
        album_circle_filter = {
          key: 'circle_status',
          label_key: 'admin.filters.circle_status.label',
          include_blank: true,
          options: [
            %w[missing サークル未設定],
            %w[present サークル設定済み]
          ],
          apply: lambda { |scope, value|
            case value
            when 'missing'
              scope.missing_circles
            when 'present'
              scope.where(id: CirclesAlbum.select(:album_id))
            else
              scope
            end
          }
        }
        album_delivery_filter = {
          key: 'not_delivered',
          label_key: 'admin.filters.not_delivered.label',
          include_blank: true,
          options: [
            %w[any 揃っていない],
            *Admin::StreamingService.all.map { |service| [service.key.to_s, "#{service.label} にない"] }
          ],
          apply: lambda { |scope, value|
            case value
            when 'any'
              complete_albums = Admin::StreamingService.all.reduce(Album.unscoped) do |albums, service|
                albums.where(id: service.current_albums.select(:album_id))
              end
              scope.where.not(id: complete_albums.select(:id))
            when *Admin::StreamingService.all.map { |service| service.key.to_s }
              scope.where.not(id: Admin::StreamingService.find!(value).current_albums.select(:album_id))
            else
              scope
            end
          }
        }
        album_wave_filter = {
          key: 'wave',
          label_key: 'admin.filters.wave.label',
          include_blank: true,
          options: -> { Admin::ImportWaves.new.all.map { |wave| [wave.key, "#{wave.key} の回（#{wave.albums_count}枚）"] } },
          apply: ->(scope, value) { Admin::ImportWaves.new.filter(scope, value) }
        }
        # 選択肢が多すぎて並べられないため、ほかの一覧の件数から開いたときだけ効く。
        album_circle_reference_filter = {
          key: 'circle',
          label_key: 'admin.resources.circles.label',
          control: :reference,
          options: [],
          describe: ->(value) { Circle.find_by(id: value)&.name },
          apply: ->(scope, value) { scope.where(id: CirclesAlbum.where(circle_id: value).select(:album_id)) }
        }
        track_original_song_reference_filter = {
          key: 'original_song',
          label_key: 'admin.resources.original_songs.label',
          control: :reference,
          options: [],
          describe: ->(value) { OriginalSong.find_by(code: value)&.title },
          apply: ->(scope, value) { scope.where(id: TracksOriginalSong.where(original_song_code: value).select(:track_id)) }
        }
        line_music_replacement_filter = {
          key: 'replacement',
          label_key: 'admin.filters.replacement.label',
          include_blank: true,
          options: [%w[available 差し替えられる]],
          apply: ->(scope, value) { value == 'available' ? scope.merge(LineMusicAlbum.unscoped.with_available_replacement) : scope }
        }
        artist_service_filter = {
          key: 'streaming_type',
          label_key: 'admin.filters.streaming_type.label',
          include_blank: true,
          options: MasterArtist.streaming_types.keys.map { |key| [key, Admin::StreamingService.find!(key).label] },
          apply: ->(scope, value) { MasterArtist.streaming_types.key?(value) ? scope.where(streaming_type: value) : scope }
        }
        missing_streaming_track_filter = {
          key: 'missing_streaming_track',
          label_key: 'admin.filters.missing_streaming_track.label',
          include_blank: true,
          options: Admin::StreamingService.all.map { |service| [service.key.to_s, "#{service.label} にない"] },
          apply: lambda { |scope, value|
            service = Admin::StreamingService.all.find { |candidate| candidate.key.to_s == value }
            service ? scope.where.missing(service.track_association) : scope
          }
        }
        original_songs_count_filter = {
          key: 'original_songs_count',
          label_key: 'admin.filters.original_songs_count.label',
          include_blank: true,
          options: [
            %w[none 原曲未設定],
            %w[present 原曲1曲以上],
            %w[multiple 原曲2曲以上]
          ],
          apply: lambda { |scope, value|
            Admin::Resource.track_original_songs_count_scope(scope, value)
          }
        }
        original_type_filter = {
          key: 'original_type',
          label_key: 'admin.filters.original_type.label',
          control: :combobox,
          include_blank: true,
          multiple: true,
          options: Original.original_types.keys.map { |type| [type, Original::TYPE_LABELS.fetch(type.to_sym)] },
          apply: lambda { |scope, value|
            values = Array(value).filter_map do |original_type|
              original_type.to_s if Original.original_types.key?(original_type.to_s)
            end.uniq
            next scope if values.empty?

            next scope.where(original_type: values) if scope.klass == Original

            scope.where(original_code: Original.where(original_type: values).select(:code))
          }
        }
        original_filter = {
          key: 'original',
          label_key: 'admin.filters.original.label',
          control: :combobox,
          include_blank: true,
          multiple: true,
          options: lambda {
            originals_by_type = Original.order(:code).pluck(:code, :short_title, :original_type).group_by do |_code, _short_title, original_type|
              original_type
            end

            Original.original_types.keys.flat_map do |original_type|
              originals_by_type.fetch(original_type, []).map do |code, short_title, _type|
                [code, [code, short_title].compact_blank.join(' / '), Original::TYPE_LABELS.fetch(original_type.to_sym)]
              end
            end
          },
          apply: lambda { |scope, value|
            values = Array(value).map { |original_code| original_code.to_s.strip }.compact_blank.uniq
            next scope if values.empty?

            scope.where(original_code: Original.where(code: values).select(:code))
          }
        }
        track_catalog_type_filter = {
          key: 'catalog_type',
          label_key: 'admin.filters.catalog_type.label',
          include_blank: true,
          options: [
            %w[original_or_other オリジナル・その他],
            %w[touhou_arrangement 東方アレンジ]
          ],
          apply: lambda { |scope, value|
            case value
            when 'original_or_other'
              scope.original_or_other
            when 'touhou_arrangement'
              scope.where(id: Track.touhou_arrangements.select(:id))
            else
              scope
            end
          }
        }
        audio_feature_profile_filter = {
          key: 'audio_feature_profile',
          label_key: 'admin.filters.audio_feature_profile.label',
          include_blank: true,
          options: [
            %w[high_energy 高エネルギー],
            %w[low_energy 低エネルギー],
            %w[danceable 踊りやすい],
            %w[positive 明るい],
            %w[melancholic 暗め],
            %w[acoustic アコースティック],
            %w[instrumental インスト寄り],
            %w[live ライブ感あり],
            %w[speechy 語り多め]
          ],
          apply: lambda { |scope, value|
            case value
            when 'high_energy'
              scope.where(energy: 0.7..)
            when 'low_energy'
              scope.where(energy: ..0.3)
            when 'danceable'
              scope.where(danceability: 0.7..)
            when 'positive'
              scope.where(valence: 0.7..)
            when 'melancholic'
              scope.where(valence: ..0.3)
            when 'acoustic'
              scope.where(acousticness: 0.7..)
            when 'instrumental'
              scope.where(instrumentalness: 0.5..)
            when 'live'
              scope.where(liveness: 0.8..)
            when 'speechy'
              scope.where(speechiness: 0.33..)
            else
              scope
            end
          }
        }
        audio_tempo_filter = {
          key: 'audio_tempo',
          label_key: 'admin.filters.audio_tempo.label',
          include_blank: true,
          options: [
            ['slow', 'ゆったり（90 BPM未満）'],
            ['medium', '標準（90-139 BPM）'],
            ['fast', '速い（140 BPM以上）']
          ],
          apply: lambda { |scope, value|
            case value
            when 'slow'
              scope.where(tempo: ...90)
            when 'medium'
              scope.where(tempo: 90...140)
            when 'fast'
              scope.where(tempo: 140..)
            else
              scope
            end
          }
        }
        audio_mode_filter = {
          key: 'audio_mode',
          label_key: 'admin.filters.audio_mode.label',
          include_blank: true,
          options: [
            %w[major メジャー],
            %w[minor マイナー]
          ],
          apply: lambda { |scope, value|
            case value
            when 'major'
              scope.where(mode: 1)
            when 'minor'
              scope.where(mode: 0)
            else
              scope
            end
          }
        }
        audio_loudness_filter = {
          key: 'audio_loudness',
          label_key: 'admin.filters.audio_loudness.label',
          include_blank: true,
          options: [
            ['quiet', '静かめ（-20 dB未満）'],
            ['standard', '標準（-20〜-8 dB）'],
            ['loud', '大きめ（-8 dB以上）']
          ],
          apply: lambda { |scope, value|
            case value
            when 'quiet'
              scope.where(loudness: ...-20)
            when 'standard'
              scope.where(loudness: -20...-8)
            when 'loud'
              scope.where(loudness: -8..)
            else
              scope
            end
          }
        }
        audio_duration_filter = {
          key: 'audio_duration',
          label_key: 'admin.filters.audio_duration.label',
          include_blank: true,
          options: [
            ['short', '短い（2分未満）'],
            ['standard', '標準（2〜6分）'],
            ['long', '長い（6分以上）']
          ],
          apply: lambda { |scope, value|
            case value
            when 'short'
              scope.where(duration_ms: ...120_000)
            when 'standard'
              scope.where(duration_ms: 120_000...360_000)
            when 'long'
              scope.where(duration_ms: 360_000..)
            else
              scope
            end
          }
        }
        audio_time_signature_filter = {
          key: 'audio_time_signature',
          label_key: 'admin.filters.audio_time_signature.label',
          include_blank: true,
          options: [
            ['triple', '3拍子'],
            ['common', '4拍子'],
            ['irregular', '変拍子（5拍子以上）']
          ],
          apply: lambda { |scope, value|
            case value
            when 'triple'
              scope.where(time_signature: 3)
            when 'common'
              scope.where(time_signature: 4)
            when 'irregular'
              scope.where(time_signature: 5..)
            else
              scope
            end
          }
        }
        audio_data_quality_filter = {
          key: 'audio_data_quality',
          label_key: 'admin.filters.audio_data_quality.label',
          include_blank: true,
          options: [
            %w[missing_analysis_url 解析URLなし],
            %w[missing_payload ペイロードなし]
          ],
          apply: lambda { |scope, value|
            case value
            when 'missing_analysis_url'
              scope.where(analysis_url: [nil, ''])
            when 'missing_payload'
              scope.where(payload: nil)
            else
              scope
            end
          }
        }
        album_original_songs_filter = {
          key: 'tracks_original_songs',
          label_key: 'admin.filters.tracks_original_songs.label',
          include_blank: true,
          options: [
            %w[missing 未設定の楽曲あり]
          ],
          apply: lambda { |scope, value|
            case value
            when 'missing'
              scope.tracks_missing_original_songs
            else
              scope
            end
          }
        }
        track_preview_includes = [
          { album: album_preview_includes },
          :original_songs,
          { spotify_tracks: :spotify_album },
          { apple_music_tracks: :apple_music_album },
          { ytmusic_tracks: :ytmusic_album },
          { line_music_tracks: :line_music_album }
        ]

        [
          new(
            key: 'albums',
            model_class_name: 'Album',
            identifier_attributes: %i[jan_code],
            index_attributes: %i[ytmusic_album_distributed_on jan_code circle_name spotify_album_name apple_music_album_name ytmusic_album_name line_music_album_name is_touhou],
            detail_attributes: %i[id ytmusic_album_distributed_on jan_code is_touhou title_source_override display_title_source created_at updated_at],
            form_attributes: %i[jan_code is_touhou title_source_override],
            search_scope: ->(scope, pattern) { Admin::CatalogSearch.albums(scope, pattern) },
            filter_definitions: [
              album_delivery_filter,
              album_original_songs_filter,
              album_circle_filter,
              album_wave_filter,
              touhou_filter.call,
              album_circle_reference_filter
            ],
            hidden_relations: %i[circles_albums],
            includes: album_index_includes,
            action_class_names: %w[BulkRetrieval ChangeTouhouFlag SetCircles]
          ),
          new(
            key: 'tracks',
            model_class_name: 'Track',
            identifier_attributes: %i[isrc],
            index_attributes: %i[ytmusic_album_distributed_on display_name display_album_name circle_name jan_code isrc streaming_tracks_status is_touhou original_songs_count],
            detail_attributes: %i[id ytmusic_album_distributed_on display_name display_album_name circle_name jan_code isrc streaming_tracks_status is_touhou original_songs_count created_at updated_at],
            form_attributes: %i[jan_code isrc is_touhou],
            search_scope: ->(scope, pattern) { Admin::CatalogSearch.tracks(scope, pattern) },
            filter_definitions: [
              original_songs_count_filter,
              missing_streaming_track_filter,
              track_catalog_type_filter,
              touhou_filter.call,
              track_original_song_reference_filter
            ],
            includes: track_preview_includes,
            hidden_relations: %i[tracks_original_songs],
            default_order: ->(scope) { scope.order(jan_code: :desc, id: :asc) },
            action_class_names: %w[AutoAssignOriginalSongs ExportMissingOriginalSongsTracks ImportTracksWithOriginalSongs ChangeTouhouFlag]
          ),
          new(
            key: 'circles',
            model_class_name: 'Circle',
            identifier_attributes: %i[name],
            hidden_relations: %i[circles_albums],
            index_attributes: %i[name albums_count created_at],
            form_attributes: %i[name],
            search_attributes: %i[name]
          ),
          new(
            key: 'originals',
            model_class_name: 'Original',
            index_attributes: %i[code title short_title original_type series_order],
            form_attributes: %i[code title short_title original_type series_order],
            search_attributes: %i[code title short_title],
            filter_definitions: [original_type_filter]
          ),
          new(
            key: 'original_songs',
            model_class_name: 'OriginalSong',
            identifier_attributes: %i[code title],
            index_attributes: %i[code original_code title composer track_number is_duplicate],
            form_attributes: %i[code original_code title composer track_number is_duplicate],
            search_scope: lambda { |scope, pattern|
              Admin::Resource.associated_search(
                scope,
                pattern,
                associations: %i[original],
                columns: [%i[original_songs code], %i[original_songs title], %i[original_songs composer], %i[originals title], %i[originals short_title]]
              )
            },
            filter_definitions: [original_type_filter, original_filter],
            includes: :original,
            hidden_relations: %i[tracks_original_songs apple_music_tracks spotify_tracks],
            default_order: ->(scope) { scope.order(code: :asc) }
          ),
          new(
            key: 'master_artists',
            model_class_name: 'MasterArtist',
            index_attributes: %i[name key streaming_type],
            form_attributes: %i[name key streaming_type],
            search_attributes: %i[name key],
            filter_definitions: [artist_service_filter]
          ),
          new(
            key: 'spotify_albums',
            model_class_name: 'SpotifyAlbum',
            index_attributes: %i[name circle_name album_id active release_date tracks_status total_tracks spotify_id],
            form_attributes: %i[album_id spotify_id album_type name label url release_date total_tracks active payload],
            search_scope: lambda { |scope, pattern|
              Admin::Resource.associated_search(
                scope,
                pattern,
                associations: [{ album: :circles }],
                columns: [
                  %i[spotify_albums name],
                  %i[spotify_albums spotify_id],
                  %i[spotify_albums label],
                  %i[albums jan_code],
                  %i[circles name]
                ]
              )
            },
            filter_definitions: [
              {
                key: 'display',
                label_key: 'admin.filters.spotify_album_display.label',
                default: 'active',
                options: [
                  %w[active 今の版],
                  %w[duplicated_active 今の版（重複あり）],
                  %w[duplicated_all 今の版と旧版（重複あり）],
                  %w[inactive 旧版],
                  %w[all すべての版]
                ],
                apply: lambda { |scope, value|
                  duplicate_album_ids = SpotifyAlbum.unscoped
                                                    .select(:album_id)
                                                    .group(:album_id)
                                                    .having('COUNT(*) > 1')

                  case value
                  when 'duplicated_active'
                    scope.active.where(album_id: duplicate_album_ids)
                  when 'duplicated_all'
                    scope.where(album_id: duplicate_album_ids)
                  when 'inactive'
                    scope.inactive
                  when 'all'
                    scope
                  else
                    scope.active
                  end
                }
              },
              track_status_filter.call(:spotify_tracks),
              touhou_filter.call
            ],
            includes: [:spotify_tracks, { album: album_preview_includes }],
            action_class_names: %w[FetchSpotifyAlbum FetchMissingSpotifyAlbumByAppleMusicJan UpdateSpotifyAlbum]
          ),
          new(
            key: 'spotify_tracks',
            model_class_name: 'SpotifyTrack',
            index_attributes: %i[name circle_name album_id track_id spotify_album_id disc_number track_number spotify_id],
            form_attributes: %i[album_id track_id spotify_album_id spotify_id name label url release_date disc_number track_number duration_ms payload],
            search_scope: lambda { |scope, pattern|
              Admin::Resource.associated_search(
                scope,
                pattern,
                associations: [{ album: :circles }, :spotify_album, :track],
                columns: [
                  %i[spotify_tracks name],
                  %i[spotify_tracks spotify_id],
                  %i[spotify_tracks label],
                  %i[albums jan_code],
                  %i[circles name],
                  %i[spotify_albums name],
                  %i[tracks isrc]
                ]
              )
            },
            filter_definitions: [touhou_filter.call],
            includes: [
              { album: album_preview_includes },
              :spotify_album,
              { track: track_preview_includes }
            ],
            action_class_names: %w[FetchMissingSpotifyTracks UpdateSpotifyTrack]
          ),
          new(
            key: 'spotify_track_audio_features',
            model_class_name: 'SpotifyTrackAudioFeature',
            index_attributes: %i[spotify_id track_id spotify_track_id tempo loudness energy danceability valence],
            form_attributes: %i[
              track_id spotify_track_id spotify_id acousticness analysis_url danceability duration_ms energy instrumentalness
              key liveness loudness mode speechiness tempo time_signature valence payload
            ],
            search_scope: ->(scope, pattern) { Admin::Resource.spotify_track_audio_feature_search(scope, pattern) },
            filter_definitions: [
              audio_feature_profile_filter,
              audio_tempo_filter,
              audio_mode_filter,
              audio_loudness_filter,
              audio_duration_filter,
              audio_time_signature_filter,
              audio_data_quality_filter
            ],
            includes: [
              { track: track_preview_includes },
              { spotify_track: [{ album: album_preview_includes }, :spotify_album, { track: track_preview_includes }] }
            ],
            default_order: ->(scope) { Admin::Resource.spotify_track_audio_feature_order(scope) },
            action_class_names: %w[FetchSpotifyAudioFeatures FetchMissingSpotifyAudioFeatures]
          ),
          new(
            key: 'apple_music_albums',
            model_class_name: 'AppleMusicAlbum',
            index_attributes: %i[name circle_name album_id release_date tracks_status total_tracks apple_music_id],
            form_attributes: %i[album_id apple_music_id name label url release_date total_tracks payload],
            search_scope: lambda { |scope, pattern|
              Admin::Resource.associated_search(
                scope,
                pattern,
                associations: [{ album: :circles }],
                columns: [
                  %i[apple_music_albums name],
                  %i[apple_music_albums apple_music_id],
                  %i[apple_music_albums label],
                  %i[albums jan_code],
                  %i[circles name]
                ]
              )
            },
            filter_definitions: [track_status_filter.call(:apple_music_tracks), touhou_filter.call],
            includes: [:apple_music_tracks, { album: album_preview_includes }],
            action_class_names: %w[
              FetchAppleMusicAlbum
              FetchAppleMusicVariousArtistsAlbum
              FetchAppleMusicAlbumById
              UpdateAppleMusicAlbum
            ]
          ),
          new(
            key: 'apple_music_tracks',
            model_class_name: 'AppleMusicTrack',
            index_attributes: %i[name artist_name composer_name circle_name album_id track_id apple_music_album_id disc_number track_number apple_music_id],
            form_attributes: %i[album_id track_id apple_music_album_id apple_music_id name label artist_name composer_name url release_date disc_number track_number duration_ms payload],
            search_scope: lambda { |scope, pattern|
              Admin::Resource.associated_search(
                scope,
                pattern,
                associations: [{ album: :circles }, :apple_music_album, :track],
                columns: [
                  %i[apple_music_tracks name],
                  %i[apple_music_tracks apple_music_id],
                  %i[apple_music_tracks artist_name],
                  %i[apple_music_tracks composer_name],
                  %i[apple_music_tracks label],
                  %i[albums jan_code],
                  %i[circles name],
                  %i[apple_music_albums name],
                  %i[tracks isrc]
                ]
              )
            },
            filter_definitions: [touhou_filter.call],
            includes: [
              { album: album_preview_includes },
              :apple_music_album,
              { track: track_preview_includes }
            ],
            action_class_names: %w[FetchAppleMusicTrack FetchMissingAppleMusicTracks FetchAppleMusicTrackByIsrc UpdateAppleMusicTrack]
          ),
          new(
            key: 'line_music_albums',
            model_class_name: 'LineMusicAlbum',
            index_attributes: %i[name circle_name album_id release_date tracks_status catalog_availability line_music_id],
            detail_attributes: %i[
              id name circle_name album_id release_date tracks_status catalog_availability
              unavailable_catalog_tracks total_tracks line_music_id url pending_replacement_line_music_id
              pending_replacement_url payload created_at updated_at
            ],
            form_attributes: %i[album_id line_music_id name url release_date total_tracks payload],
            search_scope: lambda { |scope, pattern|
              Admin::Resource.associated_search(
                scope,
                pattern,
                associations: [{ album: :circles }],
                columns: [
                  %i[line_music_albums name],
                  %i[line_music_albums line_music_id],
                  %i[albums jan_code],
                  %i[circles name]
                ]
              )
            },
            filter_definitions: [track_status_filter.call(:line_music_tracks), line_music_replacement_filter, touhou_filter.call],
            includes: [
              :line_music_tracks,
              {
                album: album_preview_includes + [
                  { tracks: %i[apple_music_tracks spotify_tracks ytmusic_tracks] }
                ]
              }
            ],
            action_class_names: %w[
              FetchLineMusicAlbum
              UpdateLineMusicAlbum
              ProcessLineMusicJanToAlbumIds
              DetectLineMusicAlbumReplacements
              DetectLineMusicAlbumReplacement
              ReplaceLineMusicAlbum
            ]
          ),
          new(
            key: 'line_music_tracks',
            model_class_name: 'LineMusicTrack',
            index_attributes: %i[name circle_name album_id track_id line_music_album_id disc_number track_number line_music_id],
            form_attributes: %i[album_id track_id line_music_album_id line_music_id name url disc_number track_number payload],
            search_scope: lambda { |scope, pattern|
              Admin::Resource.associated_search(
                scope,
                pattern,
                associations: [{ album: :circles }, :line_music_album, :track],
                columns: [
                  %i[line_music_tracks name],
                  %i[line_music_tracks line_music_id],
                  %i[albums jan_code],
                  %i[circles name],
                  %i[line_music_albums name],
                  %i[tracks isrc]
                ]
              )
            },
            filter_definitions: [touhou_filter.call],
            includes: [
              { album: album_preview_includes },
              :line_music_album,
              { track: track_preview_includes }
            ],
            action_class_names: %w[FetchLineMusicTrack FetchMissingLineMusicTracks UpdateLineMusicTrack]
          ),
          new(
            key: 'ytmusic_albums',
            model_class_name: 'YtmusicAlbum',
            index_attributes: %i[distributed_on name circle_name album_id release_year tracks_status total_tracks browse_id],
            form_attributes: %i[album_id browse_id name url playlist_url release_year total_tracks payload],
            search_scope: lambda { |scope, pattern|
              Admin::Resource.associated_search(
                scope,
                pattern,
                associations: [{ album: :circles }],
                columns: [
                  %i[ytmusic_albums name],
                  %i[ytmusic_albums browse_id],
                  %i[albums jan_code],
                  %i[circles name]
                ]
              )
            },
            filter_definitions: [track_status_filter.call(:ytmusic_tracks), touhou_filter.call],
            includes: [:ytmusic_tracks, { album: album_preview_includes }],
            action_class_names: %w[
              FetchYtmusicAlbum
              ProcessYtmusicJanToAlbumBrowseIds
              UpdateYtmusicAlbumTrack
              UpdateYtmusicAlbumPayload
              UpdateAllYtmusicAlbumPayloads
              FetchYtmusicDistributionDates
              FetchYtmusicAlbumDistributionDate
            ]
          ),
          new(
            key: 'ytmusic_tracks',
            model_class_name: 'YtmusicTrack',
            index_attributes: %i[name circle_name album_id track_id ytmusic_album_id track_number video_id playlist_id],
            form_attributes: %i[album_id track_id ytmusic_album_id video_id playlist_id name url track_number payload],
            search_scope: lambda { |scope, pattern|
              Admin::Resource.associated_search(
                scope,
                pattern,
                associations: [{ album: :circles }, :ytmusic_album, :track],
                columns: [
                  %i[ytmusic_tracks name],
                  %i[ytmusic_tracks video_id],
                  %i[ytmusic_tracks playlist_id],
                  %i[albums jan_code],
                  %i[circles name],
                  %i[ytmusic_albums name],
                  %i[tracks isrc]
                ]
              )
            },
            filter_definitions: [touhou_filter.call],
            includes: [
              { album: album_preview_includes },
              :ytmusic_album,
              { track: track_preview_includes }
            ],
            action_class_names: %w[FetchYtmusicTrack FetchMissingYtmusicTracks]
          ),
          new(
            key: 'spotify_playlists',
            model_class_name: 'SpotifyPlaylist',
            index_attributes: %i[name spotify_id spotify_user_id original_song_code total followers position synced_at],
            form_attributes: %i[spotify_id spotify_user_id name total followers spotify_url original_song_code synced_at position],
            search_attributes: %i[name spotify_id spotify_user_id original_song_code]
          )
        ]
      end
    end

    def model_class
      model_class_name.constantize
    end

    def singular_key
      key.singularize
    end

    def list
      @list ||= ResourceList.for(self)
    end

    def creatable_from_list?
      key.in?(HAND_MADE_KEYS)
    end

    def label
      I18n.t("admin.resources.#{key}.label")
    end

    def description
      I18n.t("admin.resources.#{key}.description")
    end

    def actions
      Array(action_class_names).map { |class_name| Admin::Action.new(resource: self, action_class_name: class_name) }
    end

    def action_for!(key)
      actions.find { |action| action.key == key.to_s } || raise(ActiveRecord::RecordNotFound, "Unknown admin action: #{key}")
    end

    def apply_to(scope)
      scoped = includes.present? ? scope.includes(*includes) : scope
      default_order.present? ? default_order.call(scoped) : scoped
    end

    def sort(scope, attribute, direction)
      return scope unless sortable_attribute?(attribute)

      direction = sort_direction(direction)
      table = model_class.arel_table
      orderings = [direction == 'desc' ? table[attribute.to_sym].desc.nulls_last : table[attribute.to_sym].asc.nulls_last]
      primary_key = model_class.primary_key.to_sym
      if attribute.to_s != primary_key.to_s
        orderings << (direction == 'desc' ? table[primary_key].desc : table[primary_key].asc)
      end

      scope.reorder(*orderings)
    end

    def sort_direction(direction)
      direction.to_s == 'desc' ? 'desc' : 'asc'
    end

    def sortable_attribute?(attribute)
      sortable_attributes.map(&:to_s).include?(attribute.to_s)
    end

    def sortable_attributes
      Array(@sortable_attributes.presence || index_attributes.select { |attribute| column_for(attribute).present? })
    end

    def search(scope, query)
      return scope if search_scope.blank? && search_attributes.blank?

      SearchQuery.new(query).narrow(scope) do |narrowed, pattern|
        next search_scope.call(narrowed, pattern) if search_scope

        narrowed.where(search_where_clause, search_attributes.index_with { pattern })
      end
    end

    # コードや正式名との完全一致。部分一致の検索では1件に決まらないときに使う。
    def exact_match(scope, query)
      value = query.to_s.strip
      return scope.none if value.blank? || identifier_attributes.blank?

      identifier_attributes.map { |attribute| scope.where(attribute => value) }.reduce(:or)
    end

    def filter(scope, params, filters: self.filters)
      normalize_filters(params, filters:).reduce(scope) do |filtered_scope, (key, value)|
        filter_definition_for(key).fetch(:apply).call(filtered_scope, value)
      end
    end

    def normalize_filters(params, filters: self.filters)
      values = params.respond_to?(:to_unsafe_h) ? params.to_unsafe_h : params.to_h

      filters.each_with_object({}) do |filter, normalized|
        value = values.fetch(filter[:attribute], filter[:default])
        value = if filter[:multiple]
                  Array(value).filter_map { |item| item.to_s.strip.presence }.uniq
                else
                  value.to_s.strip
                end
        normalized[filter[:attribute]] = value if value.present?
      end
    end

    def filters
      Array(filter_definitions).map do |definition|
        options = definition.fetch(:options)
        options = options.call if options.respond_to?(:call)
        multiple = definition.fetch(:multiple, false)
        default = multiple ? Array(definition[:default]).map(&:to_s) : definition[:default].to_s

        {
          attribute: definition.fetch(:key).to_s,
          label: I18n.t(definition.fetch(:label_key)),
          options:,
          control: definition.fetch(:control, :select),
          include_blank: definition.fetch(:include_blank, false),
          multiple:,
          describe: definition[:describe],
          default:
        }
      end
    end

    def non_default_filters?(params, filters: self.filters)
      normalize_filters(params, filters:).any? do |key, value|
        value != filters.find { |filter| filter[:attribute] == key }.fetch(:default)
      end
    end

    def attributes_for_form
      form_attributes.map(&:to_s)
    end

    def readonly_attribute?(attribute)
      attribute.to_s.in?(readonly_attributes_for_update)
    end

    def readonly_attributes_for_update
      readonly = Array(readonly_attributes).map(&:to_s)
      readonly += attributes_for_form & READONLY_EXTERNAL_ID_ATTRIBUTES
      readonly.uniq
    end

    def form_association_for(attribute)
      return unless attribute.to_s.end_with?('_id')

      association_name = attribute.to_s.delete_suffix('_id').to_sym
      reflection = model_class.reflect_on_association(association_name)
      return unless reflection&.belongs_to? && reflection.foreign_key.to_s == attribute.to_s

      reflection
    end

    def attributes_for_detail
      Array(detail_attributes.presence || model_class.columns.map(&:name)).map(&:to_s)
    end

    def hidden_relation?(name)
      name.to_sym.in?(Array(hidden_relations))
    end

    def index_attribute_label(attribute)
      override = INDEX_ATTRIBUTE_LABEL_OVERRIDES[attribute.to_s]
      return attribute_label(override) if override

      attribute_label(attribute)
    end

    def detail_attribute_label(attribute)
      index_attribute_label(attribute)
    end

    def attribute_label(attribute)
      I18n.t(
        "admin.attributes.#{model_class.model_name.i18n_key}.#{attribute}",
        default: I18n.t("admin.attributes.common.#{attribute}", default: attribute.to_s.humanize)
      )
    end

    def json_attribute?(attribute)
      column_for(attribute)&.type.in?(%i[json jsonb])
    end

    def column_for(attribute)
      model_class.columns_hash[attribute.to_s]
    end

    def value_for(record, attribute)
      return nil unless record.respond_to?(attribute)

      record.public_send(attribute)
    end

    private

    def filter_definition_for(key)
      Array(filter_definitions).find { |definition| definition.fetch(:key).to_s == key.to_s } || raise(ArgumentError, "Unknown filter: #{key}")
    end

    def search_where_clause
      search_attributes
        .map { |attribute| "CAST(#{quoted_table_name}.#{model_class.connection.quote_column_name(attribute)} AS TEXT) ILIKE :#{attribute}" }
        .join(' OR ')
    end

    def quoted_table_name
      model_class.connection.quote_table_name(model_class.table_name)
    end

    def self.associated_search_clause(connection, columns)
      columns
        .map do |table_name, column_name|
          table = connection.quote_table_name(table_name)
          column = connection.quote_column_name(column_name)
          "CAST(#{table}.#{column} AS TEXT) ILIKE :query"
        end
        .join(' OR ')
    end
    private_class_method :associated_search_clause
  end
end
