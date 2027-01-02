class_name BigPages
extends RefCounted

## **How a big view's later pages are cut.** Whole sections are dealt into pages of columns, so no column
## starts without its heading. Heights in, indices out; no nodes.


## `heights` are the sections in reading order and `sides` the column each is written for. Each goes in its
## own column where that has room, else in the other, else on the next page. Answers a page apiece, each
## an Array of `columns` Arrays of indices.
static func deal(heights: Array[float], sides: Array[int], columns: int, room: float,
		gap: float) -> Array:
	var pages: Array = []
	var used: Array[float] = []
	for index in heights.size():
		var home := mini(sides[index], columns - 1)
		var placed := false
		if not pages.is_empty():
			for column: int in ([home, 1 - home] if columns > 1 else [home]):
				var after := used[column] + (gap if used[column] > 0.0 else 0.0) + heights[index]
				if after <= room:
					(pages.back()[column] as Array).append(index)
					used[column] = after
					placed = true
					break
		if placed:
			continue
		var page: Array = []
		used = []
		for column in columns:
			page.append([])
			used.append(0.0)
		(page[home] as Array).append(index)
		used[home] = heights[index]
		pages.append(page)
	return pages


## The tallest column on any page.
static func tallest(pages: Array, heights: Array[float], gap: float) -> float:
	var most := 0.0
	for page: Array in pages:
		for column: Array in page:
			var tall := 0.0
			for index: int in column:
				tall += heights[index] + (gap if tall > 0.0 else 0.0)
			most = maxf(most, tall)
	return most
