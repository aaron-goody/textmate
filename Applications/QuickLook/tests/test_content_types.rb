require 'json'
require 'open3'

# Quick Look picks an extension by exact content type (conformance is not
# used), so the extensions list every text type TextMate opens. This keeps
# that list in step with the document types in TextMate’s Info.plist.
class TestQuickLookContentTypes < Minitest::Test
  ROOT = File.expand_path('../../..', __dir__)

  # Document types TextMate opens that Quick Look should keep previewing its own way
  LEFT_TO_THE_SYSTEM = %w[
    com.adobe.encapsulated-postscript com.adobe.postscript com.apple.bundle
    com.apple.ical.ics com.apple.property-list com.apple.resolvable
    com.macromates.textmate.bundle com.macromates.textmate.plugin
    public.data public.directory public.html public.svg-image public.vcard
    public.xhtml
  ]

  def plist (path)
    json, status = Open3.capture2('plutil', '-convert', 'json', '-o', '-', File.join(ROOT, path))
    assert status.success?, "plutil failed for #{path}"
    JSON.parse(json)
  end

  def supported_types (kind)
    plist("Applications/QuickLook/#{kind}/Info.plist").dig('NSExtension', 'NSExtensionAttributes', 'QLSupportedContentTypes')
  end

  def test_preview_and_thumbnail_support_the_same_types
    assert_equal supported_types('Preview'), supported_types('Thumbnail')
  end

  def test_every_text_document_type_is_supported
    document_types = plist('Applications/TextMate/Info.plist')['CFBundleDocumentTypes'].flat_map { |type| type['LSItemContentTypes'] || [] }
    missing = document_types.uniq - LEFT_TO_THE_SYSTEM - supported_types('Preview')
    assert_empty missing, 'Add these to QLSupportedContentTypes in Applications/QuickLook/{Preview,Thumbnail}/Info.plist, or to LEFT_TO_THE_SYSTEM'
  end

  def test_no_type_left_to_the_system_is_claimed
    assert_empty supported_types('Preview') & LEFT_TO_THE_SYSTEM
  end

  def test_extensions_are_sandboxed
    entitlements = plist('Applications/QuickLook/Entitlements.plist')
    assert_equal true, entitlements['com.apple.security.app-sandbox'], 'App extensions must be sandboxed'
  end
end
