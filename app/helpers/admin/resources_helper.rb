# frozen_string_literal: true

module Admin
  module ResourcesHelper
    include Resources::CoverHelper
    include Resources::DeletionHelper
    include Resources::DisplayHelper
    include Resources::ExternalLinksHelper
    include Resources::FilterHelper
    include Resources::FormHelper
    include Resources::LineMusicAvailabilityHelper
    include Resources::LineMusicUnavailableTrackItemHelper
    include Resources::LineMusicUnavailableTracksHelper
    include Resources::ListHeadingHelper
    include Resources::ListHelper
    include Resources::NavigationHelper
    include Resources::PaginationHelper
    include Resources::RelationHelper
    include Resources::StatusHelper
  end
end
