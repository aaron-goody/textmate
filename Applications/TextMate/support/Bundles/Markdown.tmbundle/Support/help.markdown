## Phrase Emphasis ##

	*italic*   **bold**
	_italic_   __bold__


## Links ##

Inline:

	An [example](http://url.com/ "Title")

Reference-style labels (titles are optional):

	An [example][id]. Then, anywhere
	else in the doc, define the link:
	
	  [id]: http://example.com/  "Title"

Link with URL as text:

	<http://example.com>


## Images ##

Inline (titles are optional):

	![alt text](/path/img.jpg "Title")

Reference-style:

	![alt text][id]

	[id]: /url/to/img.jpg "Title"


## Headers ##

Setext-style:

	Header 1
	========
	
	Header 2
	--------

atx-style (closing #'s are optional):

	# Header 1 #

	## Header 2 ##

	###### Header 6


## Lists ##

Ordered, without paragraphs:

	1.  Foo
	2.  Bar

Unordered, with paragraphs:

	*   A list item.
	
		With multiple paragraphs.

	*   Bar

You can nest them:

	*   Abacus
		* answer
	*   Bubbles
		1.  bunk
		2.  bupkis
			* BELITTLER
		3. burper
	*   Cunning


## Blockquotes ##

	> Email-style angle brackets
	> are used for blockquotes.
	
	> > And, they can be nested.

	> #### Headers in blockquotes
	> 
	> * You can quote a list.
	> * Etc.


## Code Spans ##

	`<code>` spans are delimited
	by backticks.

	You can include literal backticks
	like `` `this` ``.


## Preformatted Code Blocks ##

Indent every line of a code block by at least 4 spaces or 1 tab.

	This is a normal paragraph.

	    This is a preformatted
	    code block.


## Horizontal Rules ##

Three or more dashes or asterisks:

	---
	
	* * *
	
	- - - - 


## Manual Line Breaks ##

End a line with two or more spaces:

	Roses are red,   
	Violets are blue.

Or with a backslash:

	Roses are red,\
	Violets are blue.


## Fenced Code Blocks ##

Three or more backticks or tildes, optionally followed by the language:

	```ruby
	puts "Hello"
	```


## Tables ##

Pipes separate the cells, colons in the line below the header align the column:

	| Item  | Price |
	|:------|------:|
	| Apple |  1.20 |
	| Pear  |  0.90 |


## Strikethrough, Task Lists and Links ##

	~~deleted text~~

	- [x] done
	- [ ] to do

	URLs like https://example.com become links.


## Footnotes ##

	Text with a footnote.[^1]

	[^1]: The footnote.


## Flavor ##

Show Preview and Convert to HTML render [CommonMark](https://commonmark.org) with GitHub’s extensions (cmark-gfm). Set `TM_MARKDOWN` to use another processor, e.g. `multimarkdown`.
