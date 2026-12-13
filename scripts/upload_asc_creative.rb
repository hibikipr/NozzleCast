# Uploads the App Store header and search results graphics
# (design/app-store/Creative/*-header-*.png and *-search-*.png) to the App Asset
# Library and places them on every localization of the editable iOS App Store version.
#
# Usage, from fastlane/ with the ASC_* vars set (see the Fastfile):
#   bundle exec ruby ../scripts/upload_asc_creative.rb           # dry run: prints the plan
#   bundle exec ruby ../scripts/upload_asc_creative.rb --apply   # uploads and places
#
# ASC_APP_ID is optional; without it the app is looked up by bundle id.
# Placement types, groups and specs come from Apple's reference data at run time, as Apple's
# docs ask (https://developer.apple.com/documentation/appstoreconnectapi/discovering-asset-specifications).
require "json"
require "net/http"
require "uri"
require_relative "../fastlane/lib/metadata_sync/auth"

BUNDLE_ID = "com.victormanuel.NozzleCast".freeze
CREATIVE_DIR = File.expand_path("../design/app-store/Creative", __dir__)
API = "https://api.appstoreconnect.apple.com".freeze
EDITABLE = %w[PREPARE_FOR_SUBMISSION DEVELOPER_REJECTED METADATA_REJECTED REJECTED INVALID_BINARY].freeze
APPLY = ARGV.include?("--apply")

TOKEN = MetadataSync::Auth.build_token(
  key_id: ENV.fetch("ASC_KEY_ID"), issuer_id: ENV.fetch("ASC_ISSUER_ID"),
  private_key_pem: File.read(ENV.fetch("ASC_KEY_PATH"))
)

def api(klass, path, body = nil)
  uri = URI(API + path)
  req = klass.new(uri)
  req["Authorization"] = "Bearer #{TOKEN}"
  req["Content-Type"] = "application/json"
  req.body = JSON.generate(body) if body
  res = Net::HTTP.start(uri.host, uri.port, use_ssl: true, read_timeout: 60) { |h| h.request(req) }
  raise "#{klass.name.split('::').last.upcase} #{path} -> #{res.code}: #{res.body}" unless res.code.start_with?("2")
  res.body.to_s.empty? ? {} : JSON.parse(res.body)
end

def get(path) = api(Net::HTTP::Get, path)

def name_of(entry) = entry.fetch("placementTypeId")

# The PNG's own size, read from its IHDR chunk.
def png_size(path)
  File.binread(path, 24)[16, 8].unpack("NN")
end

app_id = ENV["ASC_APP_ID"].to_s.empty? ? get("/v1/apps?filter[bundleId]=#{BUNDLE_ID}")["data"].first.fetch("id") : ENV["ASC_APP_ID"]
library_id = get("/v1/apps/#{app_id}/assetLibrary").dig("data", "id")
version = get("/v1/apps/#{app_id}/appStoreVersions?filter[platform]=IOS&limit=10")["data"]
          .find { |v| EDITABLE.include?(v.dig("attributes", "appStoreState")) }
abort "No editable iOS App Store version: create the next version in App Store Connect first." unless version
locs = get("/v1/appStoreVersions/#{version['id']}/appStoreVersionLocalizations")["data"]
puts "App #{app_id}, library #{library_id}, version #{version.dig('attributes', 'versionString')} " \
     "(#{version.dig('attributes', 'appStoreState')}), locales #{locs.map { |l| l.dig('attributes', 'locale') }.join(', ')}"

ref = get("/v1/appAssetLibraryRefData")["data"].first["attributes"]
creative_types = ref.fetch("placementTypes").select { |t| Array(t["acceptsAssetCategories"]).include?("CREATIVE_ASSETS") }

files = Dir[File.join(CREATIVE_DIR, "*-{header,search}-*.png")].sort
abort "No creative PNGs in #{CREATIVE_DIR}" if files.empty?

# The file name says where it goes; size ranges alone overlap (a header also fits the event card range).
TYPE_FOR = { "header" => "PRODUCT_PAGE_HEADER_ASSET", "search" => "APP_STORE_SEARCH_RESULTS_ASSET" }.freeze

plan = files.map do |file|
  w, h = png_size(file)
  type_id = TYPE_FOR.fetch(File.basename(file)[/-(header|search)-/, 1])
  type = creative_types.find { |t| name_of(t) == type_id }
  abort "#{type_id} is not in App Store Connect's reference data." unless type
  spec = mapping = nil
  Array(type["specMappings"]).each do |m|
    spec = ref.fetch("imageSpecs").find do |s|
      d = s["dimensions"]
      Array(m["specs"]).include?(s["specId"]) &&
        w.between?(d["minWidth"], d["maxWidth"]) && h.between?(d["minHeight"], d["maxHeight"])
    end
    break mapping = m if spec
  end
  abort "#{File.basename(file)} (#{w}x#{h}) fits no #{type_id} spec." unless spec
  group = mapping.fetch("placementGroupId")
  puts "#{File.basename(file)} #{w}x#{h} -> spec #{spec['shortName']}, #{name_of(type)} / #{group}"
  { file: file, spec: spec, type: name_of(type), group: group }
end

unless APPLY
  locs.each do |loc|
    plan.each do |p|
      existing = get("/v1/appStoreVersionLocalizations/#{loc['id']}/placements?filter[placementType]=#{p[:type]}")["data"]
      puts "  #{loc.dig('attributes', 'locale')}: #{p[:type]} has #{existing.length} placement(s); --apply replaces them"
    end
  end
  puts "Dry run. Re-run with --apply to upload and place."
  exit
end

plan.each do |p|
  file = p[:file]
  size = File.size(file)
  image = api(Net::HTTP::Post, "/v1/appAssetLibraryImages", { data: {
    type: "appAssetLibraryImages",
    attributes: { fileName: File.basename(file), fileSize: size, category: "CREATIVE_ASSETS",
                  referenceName: File.basename(file, ".png") },
    relationships: { assetLibrary: { data: { type: "appAssetLibraries", id: library_id } } }
  } })["data"]

  # Upload URLs are unauthenticated: send only the headers Apple lists, never the token.
  image.dig("attributes", "uploadOperations").each do |op|
    uri = URI(op["url"])
    req = Net::HTTPGenericRequest.new(op["method"], true, true, uri)
    op["requestHeaders"].each { |hdr| req[hdr["name"]] = hdr["value"] }
    req.body = File.binread(file, op["length"], op["offset"])
    res = Net::HTTP.start(uri.host, uri.port, use_ssl: true, read_timeout: 120) { |h| h.request(req) }
    raise "Upload part of #{File.basename(file)} failed: #{res.code}" unless res.code.start_with?("2")
  end
  api(Net::HTTP::Patch, "/v1/appAssetLibraryImages/#{image['id']}",
      { data: { type: "appAssetLibraryImages", id: image["id"], attributes: { uploaded: true } } })

  state = nil
  60.times do
    attrs = get("/v1/appAssetLibraryImages/#{image['id']}")["data"]["attributes"]
    state = attrs["state"]
    abort "#{File.basename(file)} failed processing: #{attrs['stateDetails']}" if state == "FAILED"
    if state == "PREPARE_FOR_SUBMISSION"
      warn "  matched spec #{attrs['specId']}, expected #{p[:spec]['specId']}" if attrs["specId"] != p[:spec]["specId"]
      break
    end
    sleep 5
  end
  abort "#{File.basename(file)} still #{state} after 5 minutes; re-run later." unless state == "PREPARE_FOR_SUBMISSION"
  puts "Uploaded #{File.basename(file)} (#{image['id']})"

  locs.each do |loc|
    locale = loc.dig("attributes", "locale")
    get("/v1/appStoreVersionLocalizations/#{loc['id']}/placements?filter[placementType]=#{p[:type]}")["data"].each do |old|
      api(Net::HTTP::Delete, "/v1/appAssetLibraryPlacements/#{old['id']}")
      puts "  #{locale}: removed old #{p[:type]} placement #{old['id']}"
    end
    api(Net::HTTP::Post, "/v1/appAssetLibraryPlacements", { data: {
      type: "appAssetLibraryPlacements",
      attributes: { placementType: p[:type], placementGroup: p[:group] },
      relationships: {
        image: { data: { type: "appAssetLibraryImages", id: image["id"] } },
        appStoreVersionLocalization: { data: { type: "appStoreVersionLocalizations", id: loc["id"] } }
      }
    } })
    puts "  #{locale}: placed as #{p[:type]} / #{p[:group]}"
  end
end
