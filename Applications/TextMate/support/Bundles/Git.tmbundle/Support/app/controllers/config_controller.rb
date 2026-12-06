class ConfigController < ApplicationController
  include ConfigHelper
  def index
    render "index"
  end
  
  def set
    git.config[(params[:scope] || "local"), params[:key]] = params[:value]
  end
end