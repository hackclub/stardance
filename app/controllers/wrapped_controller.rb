class WrappedController < ApplicationController
  def index
    authorize :wrapped

    @body_class = "app-layout-page"
    @wrapped = Wrapped::Summary.new(current_user)
  end
end
