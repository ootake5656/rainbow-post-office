require "test_helper"

class PetsControllerTest < ActionDispatch::IntegrationTest
  test "redirects unauthenticated user to login" do
    get new_pet_url

    assert_redirected_to login_url
  end
  test "registers the pet name before updating the owner call name on the same pet" do
    user = create(:user)
    post login_url, params: { email: user.email, password: "password" }
    assert_redirected_to root_url

    assert_difference("Pet.count", 1) do
      post pets_url, params: { pet: { name: "こむぎ" } }
    end
    assert_redirected_to owner_call_name_pets_url
    pet = user.pets.sole
    assert_equal "こむぎ", pet.name
    assert_nil pet.owner_call_name

    get owner_call_name_pets_url
    assert_response :success
    assert_no_difference("Pet.count") do
      patch owner_call_name_pets_url, params: { pet: { owner_call_name: "飼い主" } }
    end
    assert_redirected_to new_letter_url
    assert_equal "飼い主", pet.reload.owner_call_name
    assert_equal pet.id, user.pets.sole.id
  end

  test "registered pets resume the missing owner call name without creating or renaming pets" do
    pet = create(:pet, owner_call_name: nil)
    post login_url, params: { email: pet.user.email, password: "password" }

    get new_pet_url
    assert_redirected_to owner_call_name_pets_url
    assert_no_difference("Pet.count") do
      post pets_url, params: { pet: { name: "変更しない名前" } }
    end
    assert_redirected_to owner_call_name_pets_url
    assert_equal "こむぎ", pet.reload.name
    get owner_call_name_pets_url
    assert_response :success
  end

  test "completed registration keeps the existing redirect to home" do
    pet = create(:pet)
    post login_url, params: { email: pet.user.email, password: "password" }

    get new_pet_url
    assert_redirected_to root_url
    assert_no_difference("Pet.count") { post pets_url, params: { pet: { name: "変更しない名前" } } }
    assert_redirected_to root_url
    assert_equal "こむぎ", pet.reload.name
  end

  test "blank existing pet names require investigation without creating or changing pets" do
    pet = create(:pet)
    pet.update_columns(name: nil)
    post login_url, params: { email: pet.user.email, password: "password" }

    get new_pet_url
    assert_redirected_to root_url
    assert_no_difference("Pet.count") { post pets_url, params: { pet: { name: "勝手に補完しない" } } }
    assert_redirected_to root_url
    assert_equal "ペット名が未登録のため、登録内容の確認が必要です", flash[:alert]
    assert_nil pet.reload.name
  end
end
