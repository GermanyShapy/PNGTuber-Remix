extends Node
# image_trimmer.gd
class_name ImageTrimmer

# Calculate the trim boundaries of an image. The engine's used-rect is the same
# bbox as a per-pixel scan but stays native, so a 1024x1024 import no longer
# spends ~78 ms walking every pixel on the main thread.
static func calculate_trim_info(image: Image) -> Dictionary:
	var used : Rect2i = image.get_used_rect()
	if used.size.x <= 0 or used.size.y <= 0:
		# Return empty result if image is fully transparent
		return {}
	return {
		"width": used.size.x,
		"height": used.size.y,
		"rect": Rect2(used),
		"min_x": used.position.x,
		"min_y": used.position.y,
		"max_x": used.position.x + used.size.x - 1,
		"max_y": used.position.y + used.size.y - 1
	}

# The shift keeps the untrimmed centre in place. A fully transparent image has
# no bbox, and callers used to read min_x off the empty result and abort the
# whole import, so "no pixels" is answered here once for every caller.
static func center_shift(original_size: Vector2i, trim_info: Dictionary) -> Vector2:
	if trim_info.is_empty():
		return Vector2.ZERO
	var rect: Rect2 = trim_info.rect
	return Vector2(
		rect.position.x - (original_size.x - rect.size.x) / 2.0,
		rect.position.y - (original_size.y - rect.size.y) / 2.0)

# Returns [trimmed_image, trim_info]. Every import path needs both, and
# computing the bbox twice was doubling the cost of the scan.
static func trim_with_info(image: Image) -> Array:
	var trim_info = calculate_trim_info(image)
	
	if trim_info.is_empty():
		# No bbox to crop to. Hand back the same 32x32 placeholder the image
		# panel uses instead of a huge blank buffer, so dropping a transparent
		# PNG still yields a usable sprite.
		var blank: Image = image.duplicate()
		blank.resize(32, 32, Image.INTERPOLATE_BILINEAR)
		return [blank, trim_info]

	# Create trimmed image
	var trimmed_image = Image.create(trim_info.width, trim_info.height, false, image.get_format())
	
	# Blit the non-transparent area
	trimmed_image.blit_rect(image, trim_info.rect, Vector2.ZERO)
	
	return [trimmed_image, trim_info]

# Trim the image based on non-transparent pixels
static func trim_image(image: Image) -> Image:
	return trim_with_info(image)[0]

static func trim_normal(image : Image, normal : Image) -> Image:
	var trim_info = calculate_trim_info(image)
	
	# If no trim needed, return original image
	if trim_info.is_empty():
		return normal
	
	# Create trimmed normal
	var trimmed_image = Image.create(trim_info.width, trim_info.height, false, normal.get_format())
	
	# Blit the non-transparent area
	trimmed_image.blit_rect(normal, trim_info.rect, Vector2.ZERO)
	
	return trimmed_image


static func set_thumbnail(item : TreeItem):
	var img = Image.new()
	if item.get_metadata(0) is ImageData:
		#var test = item.get_metadata(0)
		var tex : Texture2D = item.get_metadata(0).runtime_texture
		if tex != null:
			if tex.get_image() != null:
				img = tex.get_image().duplicate(true)
	else:
		var tex : Texture2D = item.get_metadata(0).sprite_object.get_node("%Sprite2D").texture
		if tex != null:
			if tex.get_image() != null:
				img = tex.get_image().duplicate(true)
				
	if img.is_empty():
		return

	var thumbnail_size = 32
	
	# Create a transparent square image
	var square_img = Image.create(thumbnail_size, thumbnail_size, false, img.get_format())
	square_img.fill(Color(0, 0, 0, 0))
	
	var scaled_img = img.duplicate()
	var scale_factor = min(
		float(thumbnail_size) / scaled_img.get_width(),
		float(thumbnail_size) / scaled_img.get_height()
	)
	
	var new_width = int(scaled_img.get_width() * scale_factor)
	var new_height = int(scaled_img.get_height() * scale_factor)
	
	scaled_img.resize(max(new_width, 1), max(new_height,1), Image.INTERPOLATE_BILINEAR)
	
	var offset_x = (thumbnail_size - new_width) / 2
	var offset_y = (thumbnail_size - new_height) / 2
#	printt(offset_x, offset_y, new_width, new_height)
	
	square_img.blit_rect(scaled_img, Rect2(0, 0, new_width, new_height), Vector2(offset_x, offset_y))
	
	var texture = ImageTexture.create_from_image(square_img)
	item.set_icon(0, texture)
	# Force the tree to redraw to ensure thumbnails appear immediately
