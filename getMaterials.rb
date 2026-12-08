def getMaterials
	model=Sketchup.active_model
	mats=model.materials
	matNames=[]
	[]
	mats.each {|e| matNames.push(e.name)}
	matList=matNames.sort.join('|')
	return matList
end